// NERVA DESK: chat sin estar conectado, en una pestaña "Chat" de la ventana principal.
// - Taller: una conversación con CADA técnico (atienden por separado); el globito de cada uno en la tarjeta
//   "Soporte Nerva" abre la suya. Si un técnico le escribe, se abre sola y la ventana pasa al frente.
//   Garantías: una conversación por VIN (solo pone el VIN; la ven todos los técnicos); lo que sube queda en la
//   carpeta de ese VIN.
//   Abajo a la izquierda, el QR para seguir el chat en el celular (app web /taller/).
// - Técnico: SUS conversaciones con los talleres (con "Conectar" siempre a mano), sus garantías y el chat del equipo
//   (canales y privados). Menú ⋮ → «Chat en el celular»: QR para entrar a /equipo/ sin escribir la clave.
//   Menú ⋮ de cada conversación: «Corregir VIN» (garantía: la central renombra también su carpeta en el Drive) y
//   «Eliminar conversación» (para todos, también para el taller; menos el canal General). En «Equipo» están
//   siempre los demás técnicos: tocándolos se abre el privado.
// Todo pasa por la central (desk.devwdg.com): traduce cada mensaje al idioma de quien lo lee y guarda los archivos
// (que se copian a Google Drive). Los archivos van directo con HttpClient (el cliente de RustDesk solo maneja texto).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';

import '../common.dart';
import '../desktop/widgets/tabbar_widget.dart';
import '../models/platform_model.dart';
import 'nerva_desk.dart';
import 'nerva_llamada.dart';

const String kNervaTabChat = 'nerva-chat';
const String kNervaOptChatToken = 'nerva-chat-token';
const int kNervaMaxArchivo = 95000000; // Cloudflare corta en 100 MB
const Color _kAzul = Color(0xFF008ACE);
const Color _kVerde = Color(0xFF3FB950);
const Color _kAmbar = Color(0xFFD29922);
const Color _kGris = Color(0xFF8B949E);

// Se abren directo al tocarlos; el resto se guarda en Descargas\NervaDesk y se muestra en la carpeta (nada ejecutable).
const Set<String> _kAbribles = {
  'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'pdf', 'mp4', 'mov', 'webm', 'mp3', 'm4a', 'ogg', 'txt', 'log', 'csv'
};

String _dos(int x) => x.toString().padLeft(2, '0');
String _hora(dynamic ms) {
  if (ms is! num) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms.toInt());
  final hoy = DateTime.now();
  if (d.year == hoy.year && d.month == hoy.month && d.day == hoy.day) {
    return '${_dos(d.hour)}:${_dos(d.minute)}';
  }
  return '${_dos(d.day)}/${_dos(d.month)}';
}

String _tam(dynamic n) {
  final b = (n is num) ? n.toDouble() : 0.0;
  if (b >= 1e6) return '${(b / 1e6).toStringAsFixed(1)} MB';
  return '${(b / 1e3).ceil()} KB';
}

String _idBonito(String id) =>
    id.replaceAllMapped(RegExp(r'(\d{3})(?=\d)'), (m) => '${m[1]} ');

/// "recién", "hace 5 min", ... (para los celulares vinculados)
String nervaHaceCuanto(dynamic ms) {
  if (ms is! num) return '';
  final d = DateTime.now()
      .difference(DateTime.fromMillisecondsSinceEpoch(ms.toInt()));
  if (d.inMinutes < 1) return nt('t_recien');
  if (d.inMinutes < 60) return nt('t_haceMin').replaceAll('{n}', '${d.inMinutes}');
  if (d.inHours < 24) return nt('t_haceH').replaceAll('{n}', '${d.inHours}');
  return nt('t_haceD').replaceAll('{n}', '${d.inDays}');
}

/// VIN como lo guarda la central: mayúsculas, sin espacios ni guiones; O y Q son 0, I es 1.
String nervaNormVin(String x) => x
    .toUpperCase()
    .replaceAll(RegExp(r'[\s.\-_/]'), '')
    .replaceAll(RegExp(r'[OQ]'), '0')
    .replaceAll('I', '1');
bool nervaVinValido(String v) => RegExp(r'^[A-HJ-NPR-Z0-9]{17}$').hasMatch(v);
const TextStyle _kEstiloVin =
    TextStyle(fontFamily: 'Consolas', fontFamilyFallback: ['monospace'], letterSpacing: 0.5);

/// Abre (o muestra) la pestaña Chat. enfocar=false: la agrega sin dejar de mostrar la pestaña actual.
void abrirPestanaChat({bool enfocar = true, String? sala}) {
  // taller sin autorizar: no tiene chat
  if (!NervaDesk.i.esTecnico.value && NervaDesk.i.autorizado.value != true) return;
  try {
    final tc = Get.find<DesktopTabController>();
    final antes = tc.state.value.selected;
    final yaEsta = tc.state.value.tabs.any((t) => t.key == kNervaTabChat);
    if (!yaEsta || enfocar) {
      tc.add(TabInfo(
          key: kNervaTabChat,
          label: 'Chat',
          selectedIcon: Icons.forum,
          unselectedIcon: Icons.forum_outlined,
          page: const NervaChatPage(key: ValueKey(kNervaTabChat))));
      if (!enfocar) tc.jumpTo(antes);
    }
    if (sala != null) NervaChat.i.abrir(sala);
  } catch (e) {
    debugPrint('Nerva chat: $e');
  }
}

class NervaChat {
  NervaChat._();
  static final NervaChat i = NervaChat._();
  NervaDesk get n => NervaDesk.i;

  final Map<String, RxList<Map<String, dynamic>>> _msgs = {};
  final Map<String, int> _v = {};
  // Conversación elegida. Técnico: t:<ID> | g:<ID>:<VIN> | c:<canal> | d:<a>+<b>.
  // Taller: el usuario del técnico o g:<VIN> (una garantía).
  final salaAbierta = ''.obs;
  final sinLeer = 0.obs;
  final sinLeerDe = <String, int>{}.obs; // taller: sin leer de cada técnico y de cada garantía
  final garantias = <Map<String, dynamic>>[].obs; // taller: [{vin, tecnico, creada, ult, n, leido}]
  final salas = <Map<String, dynamic>>[].obs;
  final tecnicos = <Map<String, dynamic>>[].obs;
  final yo = <String, dynamic>{}.obs;
  final habilitado = true.obs; // taller: false si su ID ya está registrado en otro equipo
  final leidoOtros = <String, int>{}.obs;
  final conChat = <String, bool>{}.obs; // técnico: ese taller ya tiene la versión con chat
  final subidas = <String, double>{}.obs;

  Timer? _timer;
  bool _ocupado = false;
  int _tic = 0;
  int _ultimaAlta = 0;
  final Map<String, int> _antesDe = {}; // taller: sin leer de cada técnico en la consulta anterior
  String _miId = ''; // taller: su ID
  bool _primera = true;
  final Map<String, int> _ultN = {};
  // taller: cuándo se creó cada conversación; si cambia, se borró (y quizás se volvió a abrir): lo guardado no va
  final Map<String, dynamic> _creada = {};

  RxList<Map<String, dynamic>> mensajes(String sala) =>
      _msgs.putIfAbsent(sala, () => <Map<String, dynamic>>[].obs);

  String get _token {
    try {
      return bind.mainGetLocalOption(key: kNervaOptChatToken);
    } catch (_) {
      return '';
    }
  }

  bool get esTecnico => n.esTecnico.value;
  // Taller: el idioma en que la central le traduce (el de la agenda, si el técnico lo fijó, o el de la PC).
  String? idiomaTaller;
  String get miIdioma => esTecnico
      ? (yo['idioma']?.toString() ?? nervaIdioma())
      : (idiomaTaller ?? nervaIdioma());

  bool get pestanaVisible {
    try {
      final s = Get.find<DesktopTabController>().state.value;
      return s.tabs.isNotEmpty && s.selectedTabInfo.key == kNervaTabChat;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _alFrente() async {
    try {
      return await windowManager.isFocused() && pestanaVisible;
    } catch (_) {
      return pestanaVisible;
    }
  }

  void iniciar() {
    if (_timer != null) return;
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => _ciclo());
    _ciclo();
    if (esTecnico) _pestanaTecnico();
  }

  /// Al entrar o salir del modo técnico.
  void reiniciar() {
    _msgs.clear();
    _v.clear();
    _ultN.clear();
    _creada.clear();
    salas.clear();
    yo.clear();
    sinLeer.value = 0;
    sinLeerDe.clear();
    garantias.clear();
    salaAbierta.value = '';
    _antesDe.clear();
    _primera = true;
    if (esTecnico) _pestanaTecnico();
    _ciclo();
  }

  void _pestanaTecnico() {
    WidgetsBinding.instance.addPostFrameCallback(
        (_) => Timer(const Duration(milliseconds: 400), () {
              if (esTecnico) abrirPestanaChat(enfocar: false);
            }));
  }

  Future<void> _ciclo() async {
    if (_ocupado) return;
    _ocupado = true;
    try {
      _tic++;
      if (esTecnico) {
        if (_tic % 3 == 1) await _cargarSalas();
        // los equipos registrados: los contactos del chat (los que todavía no tienen conversación)
        if (_tic % 20 == 2) unawaited(n.cargarAgenda());
        final s = salaAbierta.value;
        if (s.isNotEmpty && pestanaVisible) await cargarSala(s);
      } else if (n.autorizado.value == true &&
          (await _alFrente() ? _tic % 2 == 0 : _tic % 4 == 1)) {
        // (solo si el equipo está autorizado: si no, la central no le contesta)
        // cada 6 s con el chat a la vista, cada 12 s si no (la central limita 1500 consultas por hora e IP)
        await _cicloTaller();
      }
    } catch (_) {
    } finally {
      _ocupado = false;
    }
  }

  void _fusionar(String sala, dynamic lista) {
    if (lista is! List || lista.isEmpty) return;
    final ms = mensajes(sala);
    final porN = {for (final m in ms) (m['n'] as num).toInt(): m};
    for (final x in lista.whereType<Map>()) {
      final m = Map<String, dynamic>.from(x);
      porN[(m['n'] as num).toInt()] = m;
    }
    final orden = porN.keys.toList()..sort();
    ms.assignAll(orden.map((k) => porN[k]!));
  }

  // ---------------- Taller ----------------

  Future<void> _cicloTaller() async {
    final id = await n.miId();
    if (id.isEmpty) return;
    _miId = id;
    if (_token.isEmpty) {
      final ahora = DateTime.now().millisecondsSinceEpoch;
      if (ahora - _ultimaAlta < 10 * 60000) return;
      _ultimaAlta = ahora;
      final r = await n.central('POST', '/api/chat/alta?id=$id',
          cuerpo: {'idioma': nervaIdioma()});
      if (r.statusCode == 409) {
        habilitado.value = false;
        return;
      }
      if (r.statusCode != 200) return;
      final token = n.json(r)['token']?.toString() ?? '';
      if (token.isEmpty) return;
      await bind.mainSetLocalOption(key: kNervaOptChatToken, value: token);
      habilitado.value = true;
    }
    // todas las conversaciones de este taller (una por técnico) en una sola consulta
    final r = await n.central('GET',
        '/api/chat/conversaciones?id=$id&v=${_v['*'] ?? 0}&idioma=${nervaIdioma()}',
        taller: _token);
    if (r.statusCode == 401) {
      // el técnico restableció el chat de este equipo: se vuelve a dar de alta
      await bind.mainSetLocalOption(key: kNervaOptChatToken, value: '');
      _ultimaAlta = 0;
      return;
    }
    if (r.statusCode != 200) return;
    final j = n.json(r);
    final l = j['idioma']?.toString() ?? '';
    if (kNervaIdiomas.contains(l)) idiomaTaller = l;
    n.ponerTecnicos(j['tecnicos']);
    final conv = (j['conv'] as Map?) ?? {};
    final gs = ((j['garantias'] as List?) ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final sinMsgs = gs.map((g) => Map<String, dynamic>.from(g)..remove('mensajes')).toList();
    if (jsonEncode(sinMsgs) != jsonEncode(garantias.toList())) garantias.assignAll(sinMsgs);
    // una entrada por conversación: cada técnico (clave = su usuario) y cada garantía (clave = g:<VIN>)
    final entradas = <String, Map>{
      for (final e in conv.entries)
        e.key.toString(): (e.value is Map) ? e.value as Map : const {},
      for (final g in gs) 'g:${g['vin']}': g,
    };
    for (final e in entradas.entries) {
      final cre = e.value['creada'];
      if (_creada.containsKey(e.key) && _creada[e.key] != cre) {
        mensajes(e.key).clear();
        _antesDe.remove(e.key);
      }
      _creada[e.key] = cre;
    }
    // la garantía abierta tiene el VIN corregido: se sigue en la del VIN nuevo; las borradas se olvidan
    final abiertaT = salaAbierta.value;
    if (abiertaT.startsWith('g:') && !entradas.containsKey(abiertaT)) {
      final g = gs.firstWhereOrNull(
          (x) => ((x['vinAntes'] as List?) ?? []).contains(abiertaT.substring(2)));
      salaAbierta.value = g != null ? 'g:${g['vin']}' : '';
    }
    for (final k in _msgs.keys
        .where((k) => k.startsWith('g:') && !entradas.containsKey(k))
        .toList()) {
      _msgs[k]?.clear();
      _creada.remove(k);
      _antesDe.remove(k);
      sinLeerDe.remove(k);
    }
    final alFrente = await _alFrente();
    var total = 0;
    for (final e in entradas.entries) {
      final u = e.key;
      final x = e.value;
      _fusionar(u, x['mensajes']);
      final leido = (x['leido'] as num?)?.toInt() ?? 0;
      var nuevos = mensajes(u)
          .where((m) => m['de'] != 'taller' && (m['n'] as num).toInt() > leido)
          .length;
      if (nuevos > 0 && alFrente && salaAbierta.value == u) {
        await marcarLeido(u);
        nuevos = 0;
      }
      final antes = _antesDe[u] ?? -1;
      if (nuevos > 0 && nuevos > antes) {
        // le escribió un técnico: su conversación se abre sola (salvo que el taller esté escribiendo en otra)
        final enOtra = alFrente && salaAbierta.value.isNotEmpty && salaAbierta.value != u;
        if (!enOtra) abrirPestanaChat(enfocar: true, sala: u);
        if (antes >= 0) {
          final t = n.tecnicosTaller.firstWhereOrNull((t) => t['usuario'] == u);
          final de = u.startsWith('g:')
              ? '${nt('g_una')} ${u.substring(2)}'
              : t == null
                  ? nt('titulo')
                  : nervaNombreTec(t);
          showToast(nt('nuevoMensajeDe').replaceAll('{n}', de),
              timeout: const Duration(seconds: 6));
          if (alFrente) {
            nervaSonido();
          } else {
            unawaited(nervaAvisoWindows(
                nt('nuevoMensajeDe').replaceAll('{n}', de), ''));
          }
          if (!alFrente) {
            try {
              if (await windowManager.isMinimized()) await windowManager.restore();
              await windowManager.show();
              await windowManager.focus();
            } catch (_) {}
          }
        }
      }
      _antesDe[u] = nuevos;
      if (sinLeerDe[u] != nuevos) sinLeerDe[u] = nuevos;
      total += nuevos;
    }
    _v['*'] = (j['v'] as num?)?.toInt() ?? 0;
    sinLeer.value = total;
    if (salaAbierta.value.isEmpty && n.tecnicosTaller.isNotEmpty) {
      // de entrada: el que le escribió, si no el que está disponible, si no el primero
      final ts = n.tecnicosTaller.toList();
      final con = ts.firstWhereOrNull((t) => (sinLeerDe[t['usuario']] ?? 0) > 0) ??
          ts.firstWhereOrNull((t) => t['estado'] == 'disponible') ??
          ts.first;
      salaAbierta.value = con['usuario'].toString();
    }
  }

  // ---------------- Técnico ----------------

  Future<void> _cargarSalas() async {
    final r = await n.central('GET', '/api/tecnico/chat/salas', tecnico: true);
    if (r.statusCode != 200) return;
    final j = n.json(r);
    yo.assignAll(Map<String, dynamic>.from((j['yo'] as Map?) ?? {}));
    tecnicos.assignAll(((j['tecnicos'] as List?) ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e)));
    final ls = ((j['salas'] as List?) ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    // las que estaban y ya no están (otro técnico la borró o le corrigió el VIN): fuera de lo guardado; si era la
    // abierta, se pasa a la del VIN corregido o se cierra (un taller sin mensajes, que nunca estuvo, queda igual)
    final antes = salas.map((s) => s['sala'].toString()).toSet();
    final ahora = ls.map((s) => s['sala'].toString()).toSet();
    for (final k in antes.where((k) => !ahora.contains(k))) {
      _msgs[k]?.clear();
      _v.remove(k);
      _ultN.remove(k);
    }
    final ab = salaAbierta.value;
    if (antes.contains(ab) && !ahora.contains(ab)) {
      final m = RegExp(r'^g:(\d+):(.+)$').firstMatch(ab);
      final nueva = m == null
          ? null
          : ls.firstWhereOrNull((s) =>
              s['tipo'] == 'garantia' &&
              s['id']?.toString() == m.group(1) &&
              ((s['vinAntes'] as List?) ?? []).contains(m.group(2)));
      salaAbierta.value = nueva?['sala']?.toString() ?? '';
    }
    var total = 0;
    final abierta = salaAbierta.value;
    final visible = await _alFrente();
    final enfocada = await nervaVentanaAlFrente();
    for (final s in ls) {
      final sala = s['sala'].toString();
      final sl = (s['sinLeer'] as num?)?.toInt() ?? 0;
      final nUlt = (s['n'] as num?)?.toInt() ?? 0;
      if (s['chat'] != null) conChat[sala] = s['chat'] == true;
      final viendo = visible && sala == abierta;
      if (!viendo) total += sl;
      if (!_primera &&
          sl > 0 &&
          nUlt > (_ultN[sala] ?? 0) &&
          s['ultDe'] != yo['usuario'] &&
          !viendo) {
        showToast('${nt('t_mensajeDe')}${s['titulo']}: ${s['ultTexto']}',
            timeout: const Duration(seconds: 6));
        // y el aviso de Windows con sonido si NervaDesk no está al frente (minimizado, detrás de otra ventana o con
        // una sesión abierta); si está al frente, solo el sonido
        final txt = (s['ultTexto'] ?? '').toString();
        if (enfocada) {
          nervaSonido();
        } else {
          unawaited(nervaAvisoWindows(
              '${nt('t_mensajeDe')}${s['titulo']}', txt.isEmpty ? '📎' : txt));
        }
      }
      _ultN[sala] = nUlt;
      if (sala == abierta && ((s['v'] as num?)?.toInt() ?? 0) > (_v[sala] ?? 0)) {
        unawaited(cargarSala(sala));
      }
    }
    _primera = false;
    salas.assignAll(ls);
    sinLeer.value = total;
  }

  Future<void> cargarSala(String sala) async {
    if (!esTecnico) return _cicloTaller();
    final r = await n.central(
        'GET',
        '/api/tecnico/chat?sala=${Uri.encodeQueryComponent(sala)}&v=${_v[sala] ?? 0}',
        tecnico: true);
    if (r.statusCode != 200) return;
    final j = n.json(r);
    _fusionar(sala, j['mensajes']);
    _v[sala] = (j['v'] as num?)?.toInt() ?? 0;
    leidoOtros[sala] = (j['leidoOtros'] as num?)?.toInt() ?? 0;
    if (j['chat'] != null) conChat[sala] = j['chat'] == true;
    final ms = mensajes(sala);
    final leido = (j['leido'] as num?)?.toInt() ?? 0;
    if (ms.isNotEmpty &&
        (ms.last['n'] as num).toInt() > leido &&
        salaAbierta.value == sala &&
        await _alFrente()) {
      await marcarLeido(sala);
      final i = salas.indexWhere((s) => s['sala'] == sala);
      if (i >= 0) {
        final s = Map<String, dynamic>.from(salas[i]);
        sinLeer.value =
            (sinLeer.value - ((s['sinLeer'] as num?)?.toInt() ?? 0)).clamp(0, 9999);
        s['sinLeer'] = 0;
        salas[i] = s;
      }
    }
  }

  void abrir(String sala) {
    salaAbierta.value = sala;
    if (esTecnico) {
      final i = salas.indexWhere((s) => s['sala'] == sala && s['nueva'] == true);
      if (i >= 0) {
        salas[i] = Map<String, dynamic>.from(salas[i])
          ..['nueva'] = false
          ..['sinLeer'] = 0;
        sinLeer.value = (sinLeer.value - 1).clamp(0, 9999);
      }
      unawaited(cargarSala(sala));
    } else {
      // taller: los mensajes ya están (llegan todos juntos); si la está mirando, quedan leídos
      unawaited(() async {
        if ((sinLeerDe[sala] ?? 0) > 0 && await _alFrente()) await marcarLeido(sala);
      }());
    }
  }

  Future<String> _idTaller() async => _miId.isNotEmpty ? _miId : await n.miId();

  // Taller: a qué conversación va lo que manda (tecnico=<usuario> o garantia=<VIN>)
  String _dest(String sala) => sala.startsWith('g:')
      ? 'garantia=${Uri.encodeQueryComponent(sala.substring(2))}'
      : 'tecnico=${Uri.encodeQueryComponent(sala)}';

  /// Taller: el chat ya está dado de alta en la central (se puede pedir el QR, abrir garantías...)
  bool get chatListo => _token.isNotEmpty && habilitado.value;

  /// Taller: abre (o vuelve a abrir) la garantía de ese VIN con un técnico.
  /// Devuelve la sala 'g:<VIN>' (el VIN como lo guardó la central), 'vin' si el VIN no vale o '' si no se pudo.
  Future<String> crearGarantia(String vin, String tecnico) async {
    try {
      if (!chatListo) return '';
      final r = await n.central('POST', '/api/chat/garantia?id=${await _idTaller()}',
          cuerpo: {'vin': vin, if (tecnico.isNotEmpty) 'tecnico': tecnico},
          taller: _token);
      if (r.statusCode == 400 && n.json(r)['error'] == 'vin') return 'vin';
      if (r.statusCode != 200) return '';
      final v = ((n.json(r)['garantia'] as Map?) ?? {})['vin']?.toString() ?? '';
      if (v.isEmpty) return '';
      await _cicloTaller();
      return 'g:$v';
    } catch (_) {
      return '';
    }
  }

  Future<void> marcarLeido(String sala) async {
    final ms = mensajes(sala);
    if (ms.isEmpty) return;
    final ult = (ms.last['n'] as num).toInt();
    try {
      if (esTecnico) {
        await n.central('POST', '/api/tecnico/chat/leido',
            cuerpo: {'sala': sala, 'n': ult}, tecnico: true);
      } else {
        await n.central(
            'POST', '/api/chat/leido?id=${await _idTaller()}&${_dest(sala)}',
            cuerpo: {'n': ult}, taller: _token);
        final antes = sinLeerDe[sala] ?? 0;
        if (antes > 0) {
          sinLeer.value = (sinLeer.value - antes).clamp(0, 9999);
          sinLeerDe[sala] = 0;
        }
        _antesDe[sala] = 0;
      }
    } catch (_) {}
  }

  Future<bool> enviar(String sala, String texto) async {
    try {
      final r = esTecnico
          ? await n.central('POST', '/api/tecnico/chat/enviar',
              cuerpo: {'sala': sala, 'texto': texto}, tecnico: true)
          : await n.central(
              'POST', '/api/chat/enviar?id=${await _idTaller()}&${_dest(sala)}',
              cuerpo: {'texto': texto, 'idioma': nervaIdioma()},
              taller: _token);
      if (r.statusCode != 200) return false;
      _fusionar(sala, [n.json(r)['mensaje']]);
      if (esTecnico) unawaited(_cargarSalas());
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<String?> privado(String usuario) async {
    final r = await n.central('POST', '/api/tecnico/chat/directo',
        cuerpo: {'usuario': usuario}, tecnico: true);
    if (r.statusCode != 200) return null;
    await _cargarSalas();
    return n.json(r)['sala']?.toString();
  }

  Future<String?> canal(String nombre) async {
    final r = await n.central('POST', '/api/tecnico/chat/canal',
        cuerpo: {'nombre': nombre}, tecnico: true);
    if (r.statusCode != 200) return null;
    await _cargarSalas();
    return n.json(r)['sala']?.toString();
  }

  /// Técnico: corrige el VIN de una garantía. Devuelve la sala nueva (g:<ID>:<VIN>), 'vin' si no vale, 'existe' si
  /// ese taller ya tiene una garantía con ese VIN, o '' si no se pudo.
  Future<String> corregirVin(String sala, String vin) async {
    try {
      final r = await n.central('POST', '/api/tecnico/chat/vin',
          cuerpo: {'sala': sala, 'vin': vin}, tecnico: true);
      final j = n.json(r);
      if (r.statusCode == 400 && j['error'] == 'vin') return 'vin';
      if (r.statusCode == 409) return 'existe';
      if (r.statusCode != 200) return '';
      final nueva = j['sala']?.toString() ?? '';
      if (nueva.isEmpty) return '';
      _msgs[sala]?.clear();
      _v.remove(sala);
      salaAbierta.value = nueva;
      await _cargarSalas();
      unawaited(cargarSala(nueva));
      return nueva;
    } catch (_) {
      return '';
    }
  }

  /// Técnico: borra la conversación para todos (también para el taller). Los archivos quedan en el Drive.
  Future<bool> borrar(String sala) async {
    try {
      final r = await n.central('POST', '/api/tecnico/chat/borrar',
          cuerpo: {'sala': sala}, tecnico: true);
      if (r.statusCode != 200) return false;
      _msgs[sala]?.clear();
      _v.remove(sala);
      _ultN.remove(sala);
      if (salaAbierta.value == sala) salaAbierta.value = '';
      await _cargarSalas();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> restablecer(String id) async {
    final r = await n.central('POST', '/api/tecnico/chat/restablecer',
        cuerpo: {'id': id}, tecnico: true);
    return r.statusCode == 200;
  }

  // ---------------- Celular del taller (app web /taller/, se vincula con un QR) ----------------

  /// Código de un solo uso (vence en 10 min) para vincular un celular; null si no se pudo
  /// (sin conexión o el chat de este equipo todavía no está dado de alta).
  Future<String?> codigoCelular() async {
    try {
      if (_token.isEmpty || !habilitado.value) return null;
      final r = await n.central(
          'POST', '/api/chat/movil/codigo?id=${await _idTaller()}',
          taller: _token);
      if (r.statusCode != 200) return null;
      final c = n.json(r)['codigo']?.toString() ?? '';
      return c.isEmpty ? null : c;
    } catch (_) {
      return null;
    }
  }

  /// Celulares vinculados a este taller ({n, nombre, creado, ultimo}); null si no se pudo consultar.
  Future<List<Map<String, dynamic>>?> celulares() async {
    try {
      if (_token.isEmpty) return [];
      final r = await n.central(
          'GET', '/api/chat/moviles?id=${await _idTaller()}',
          taller: _token);
      if (r.statusCode != 200) return null;
      return ((n.json(r)['moviles'] as List?) ?? [])
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
    } catch (_) {
      return null;
    }
  }

  Future<bool> quitarCelular(String mid) async {
    try {
      final r = await n.central(
          'POST', '/api/chat/movil/quitar?id=${await _idTaller()}',
          cuerpo: {'n': mid}, taller: _token);
      return r.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  // ---------------- Celular del técnico (app web /equipo/ sin escribir la clave) ----------------

  Future<String?> codigoCelularTecnico() async {
    try {
      final r = await n.central('POST', '/api/tecnico/chat/movil/codigo', tecnico: true);
      if (r.statusCode != 200) return null;
      final c = n.json(r)['codigo']?.toString() ?? '';
      return c.isEmpty ? null : c;
    } catch (_) {
      return null;
    }
  }

  Future<List<Map<String, dynamic>>?> celularesTecnico() async {
    try {
      final r = await n.central('GET', '/api/tecnico/chat/moviles', tecnico: true);
      if (r.statusCode != 200) return null;
      return ((n.json(r)['moviles'] as List?) ?? [])
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
    } catch (_) {
      return null;
    }
  }

  Future<bool> quitarCelularTecnico(String mid) async {
    try {
      final r = await n.central('POST', '/api/tecnico/chat/movil/quitar',
          cuerpo: {'n': mid}, tecnico: true);
      return r.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  // ---------------- Archivos ----------------

  Map<String, String> cabeceras() => esTecnico
      ? {'X-ND-Tecnico': n.claveTecnico, 'User-Agent': 'NervaDesk'}
      : {
          'X-ND-Clave': kNervaClaveApp,
          'X-ND-Taller': _token,
          'User-Agent': 'NervaDesk'
        };

  String urlArchivo(String sala, String fid) => esTecnico
      ? '$kNervaCentral/api/tecnico/chat/archivo/$fid'
      : '$kNervaCentral/api/chat/archivo/$fid?id=$_miId';

  Future<void> subirArchivos(String sala, List<String> rutas) async {
    for (final p in rutas) {
      await _subir(sala, File(p));
    }
  }

  Future<void> _subir(String sala, File f) async {
    final nombre = f.path.split(RegExp(r'[\\/]')).last;
    int largo;
    try {
      largo = await f.length();
    } catch (_) {
      return;
    }
    if (largo > kNervaMaxArchivo) {
      showToast('$nombre ${nt('muyGrande')}');
      return;
    }
    final clave = '$nombre\u0000${DateTime.now().microsecondsSinceEpoch}';
    subidas[clave] = 0;
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final q = Uri.encodeQueryComponent(nombre);
      final s = Uri.encodeQueryComponent(sala);
      final uri = Uri.parse(esTecnico
          ? '$kNervaCentral/api/tecnico/chat/archivo?sala=$s&nombre=$q'
          : '$kNervaCentral/api/chat/archivo?id=${await _idTaller()}&${_dest(sala)}&nombre=$q&idioma=${nervaIdioma()}');
      final req = await c.postUrl(uri);
      cabeceras().forEach(req.headers.set);
      req.headers.contentType = ContentType.binary;
      req.contentLength = largo;
      var enviado = 0;
      await req.addStream(f.openRead().map((b) {
        enviado += b.length;
        subidas[clave] = largo == 0 ? 1 : enviado / largo;
        return b;
      }));
      final res = await req.close();
      final cuerpo = await res.transform(utf8.decoder).join();
      if (res.statusCode == 200) {
        _fusionar(sala, [(jsonDecode(cuerpo) as Map)['mensaje']]);
        if (esTecnico) unawaited(_cargarSalas());
      } else {
        showToast('$nombre: ${nt('noEnviado')}');
      }
    } catch (_) {
      showToast('$nombre: ${nt('noEnviado')}');
    } finally {
      subidas.remove(clave);
      c.close(force: true);
    }
  }

  String _nombreSeguro(Map a) => (a['nombre'] ?? 'archivo')
      .toString()
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_');

  /// Baja el archivo de la central a f. Si falla, avisa y no deja el archivo a medias.
  Future<bool> _bajarA(String sala, Map a, File f) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await c.getUrl(Uri.parse(urlArchivo(sala, a['id'].toString())));
      cabeceras().forEach(req.headers.set);
      final res = await req.close();
      if (res.statusCode != 200) {
        await res.drain<void>();
        showToast(nt('noDescargado'));
        return false;
      }
      if (((a['tam'] as num?) ?? 0) > 5000000) showToast(nt('descargando'));
      await res.pipe(f.openWrite());
      return true;
    } catch (_) {
      try {
        if (await f.exists()) await f.delete();
      } catch (_) {}
      showToast(nt('noDescargado'));
      return false;
    } finally {
      c.close(force: true);
    }
  }

  /// Tocar el adjunto: lo baja a Descargas\NervaDesk y lo abre (fotos, PDF, videos y texto); el resto se muestra
  /// en la carpeta.
  Future<void> abrirArchivo(String sala, Map a) async {
    try {
      final base = await getDownloadsDirectory() ?? await getTemporaryDirectory();
      final dir = Directory('${base.path}${Platform.pathSeparator}NervaDesk');
      await dir.create(recursive: true);
      final nombre = _nombreSeguro(a);
      final punto = nombre.lastIndexOf('.');
      final raiz = punto > 0 ? nombre.substring(0, punto) : nombre;
      final ext = punto > 0 ? nombre.substring(punto) : '';
      var f = File('${dir.path}${Platform.pathSeparator}$nombre');
      for (var i = 2; await f.exists(); i++) {
        f = File('${dir.path}${Platform.pathSeparator}$raiz ($i)$ext');
      }
      if (!await _bajarA(sala, a, f)) return;
      final e = ext.replaceFirst('.', '').toLowerCase();
      if (_kAbribles.contains(e)) {
        await launchUrl(Uri.file(f.path));
      } else if (Platform.isWindows) {
        await Process.run('explorer.exe', ['/select,', f.path]);
        showToast(nt('guardadoDescargas'));
      }
    } catch (_) {
      showToast(nt('noDescargado'));
    }
  }

  /// Botón «Descargar» de un adjunto: pregunta dónde guardarlo (Guardar como, arranca en Descargas).
  Future<void> guardarArchivo(String sala, Map a) async {
    String? ruta;
    try {
      final base = await getDownloadsDirectory();
      ruta = await FilePicker.platform.saveFile(
          dialogTitle: nt('descargar'),
          fileName: _nombreSeguro(a),
          initialDirectory: base?.path);
    } catch (_) {
      ruta = null;
    }
    if (ruta == null || ruta.isEmpty) return;
    final f = File(ruta);
    if (await _bajarA(sala, a, f)) {
      showToast('${nt('guardadoEn')} ${f.path}', timeout: const Duration(seconds: 5));
    }
  }
}

// ======================= Interfaz =======================

class NervaChatPage extends StatelessWidget {
  const NervaChatPage({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final c = NervaChat.i;
    return Obx(() {
      if (NervaDesk.i.esTecnico.value) {
        final sala = c.salaAbierta.value;
        return Row(children: [
          const SizedBox(width: 340, child: _Lateral()),
          VerticalDivider(width: 1, thickness: 1, color: Colors.grey.withOpacity(0.25)),
          Expanded(
            child: sala.isEmpty
                ? Center(
                    child: Text(nt('t_elegir'),
                        style: const TextStyle(color: _kGris)))
                : _Conversacion(key: ValueKey(sala), sala: sala),
          ),
        ]);
      }
      // taller al que le quitaron la autorización con la pestaña abierta
      if (NervaDesk.i.autorizado.value == false) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Text('${nt('p_titulo')}\n\n${nt('p_texto')} ${NervaDesk.i.miIdTexto.value}',
                textAlign: TextAlign.center),
          ),
        );
      }
      if (!c.habilitado.value) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Text(nt('chatNoHabilitado'), textAlign: TextAlign.center),
          ),
        );
      }
      // taller: a la izquierda los técnicos, a la derecha la conversación con el elegido
      final ts = NervaDesk.i.tecnicosTaller.toList();
      if (ts.isEmpty) {
        return const Center(child: CircularProgressIndicator());
      }
      var sala = c.salaAbierta.value;
      final esGarantia =
          sala.startsWith('g:') && c.garantias.any((g) => 'g:${g['vin']}' == sala);
      if (!esGarantia && !ts.any((t) => t['usuario'] == sala)) {
        sala = ts.first['usuario'].toString();
      }
      return Row(children: [
        SizedBox(width: 290, child: _LateralTaller(abierta: sala)),
        VerticalDivider(width: 1, thickness: 1, color: Colors.grey.withOpacity(0.25)),
        Expanded(child: _Conversacion(key: ValueKey('w:$sala'), sala: sala)),
      ]);
    });
  }
}

Widget _punto(Color color) => Container(
    width: 8,
    height: 8,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle));

Color _colorTec(String? e) => e == 'disponible'
    ? _kVerde
    : e == 'ocupado'
        ? _kAmbar
        : Colors.grey.withOpacity(0.5);

/// Taller: los técnicos (cada uno con su conversación), las garantías (una por VIN) y, abajo, el QR del celular.
class _LateralTaller extends StatelessWidget {
  final String abierta;
  const _LateralTaller({Key? key, required this.abierta}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final c = NervaChat.i;
    Widget fila(
        {required String sala,
        required Widget lead,
        required Widget titulo,
        required String sub}) {
      final sl = c.sinLeerDe[sala] ?? 0;
      return InkWell(
        onTap: () => c.abrir(sala),
        child: Container(
          color: sala == abierta ? _kAzul.withOpacity(0.14) : null,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(children: [
            lead,
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DefaultTextStyle.merge(
                      style: TextStyle(
                          fontWeight: sl > 0 ? FontWeight.w600 : FontWeight.normal),
                      child: titulo),
                  Text(sub,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: _kGris)),
                ],
              ),
            ),
            if (sl > 0) _globoN(sl).marginOnly(left: 6),
          ]),
        ),
      );
    }

    return Column(children: [
      SizedBox(
        height: 48,
        child: Row(children: [
          const SizedBox(width: 14),
          Expanded(
            child: Text(nt('titulo'),
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
        ]),
      ),
      Divider(height: 1, color: Colors.grey.withOpacity(0.25)),
      Expanded(
        child: Obx(() {
          final ts = NervaDesk.i.tecnicosTaller.toList();
          final gs = c.garantias.toList();
          c.sinLeerDe.length; // (que se redibuje con los sin leer)
          return ListView(children: [
            ...ts.map((t) {
              final e = t['estado']?.toString() ?? 'fuera';
              return fila(
                  sala: t['usuario'].toString(),
                  lead: _punto(_colorTec(e)),
                  titulo: Text(nervaNombreTec(t), overflow: TextOverflow.ellipsis),
                  sub: nervaEstadoTec(e));
            }),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 4, 0),
              child: Row(children: [
                Expanded(
                  child: Text(nt('g_titulo').toUpperCase(),
                      style: const TextStyle(
                          fontSize: 11, letterSpacing: 0.6, color: _kGris)),
                ),
                IconButton(
                  tooltip: nt('g_nueva'),
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.add_circle_outline, size: 20, color: _kAzul),
                  onPressed: () => dialogoGarantia(),
                ),
              ]),
            ),
            if (gs.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(nt('g_ninguna'),
                          style: const TextStyle(fontSize: 12, color: _kGris)),
                      TextButton.icon(
                        style: TextButton.styleFrom(padding: EdgeInsets.zero),
                        onPressed: () => dialogoGarantia(),
                        icon: const Icon(Icons.add, size: 16),
                        label: Text(nt('g_nueva')),
                      ),
                    ]),
              ),
            ...gs.map((g) {
              final t = NervaDesk.i.tecnicosTaller
                  .firstWhereOrNull((t) => t['usuario'] == g['tecnico']);
              return fila(
                  sala: 'g:${g['vin']}',
                  lead: const Icon(Icons.verified_user_outlined, size: 16, color: _kAzul),
                  titulo: Text(g['vin']?.toString() ?? '',
                      overflow: TextOverflow.ellipsis, style: _kEstiloVin),
                  sub: t == null ? nt('g_todos') : nervaNombreTec(t));
            }),
          ]);
        }),
      ),
      Divider(height: 1, color: Colors.grey.withOpacity(0.25)),
      const _PanelCelular(),
    ]);
  }
}

/// Taller: el QR para seguir el chat en el celular (abre la misma conversación que está mirando la PC).
/// El código sirve una vez y vence en 10 min; si un celular lo usa, avisa «vinculado».
class _PanelCelular extends StatefulWidget {
  const _PanelCelular({Key? key}) : super(key: key);

  @override
  State<_PanelCelular> createState() => _PanelCelularState();
}

class _PanelCelularState extends State<_PanelCelular> {
  final NervaChat c = NervaChat.i;
  String codigo = '';
  bool cargando = true, error = false, listo = false;
  int moviles = -1, intentos = 0;
  Timer? _vence, _mirar, _reintento;

  @override
  void initState() {
    super.initState();
    _nuevo();
  }

  @override
  void dispose() {
    _vence?.cancel();
    _mirar?.cancel();
    _reintento?.cancel();
    super.dispose();
  }

  Future<void> _nuevo() async {
    _vence?.cancel();
    _mirar?.cancel();
    _reintento?.cancel();
    setState(() {
      cargando = true;
      error = false;
      listo = false;
    });
    // recién instalado: el chat se da de alta en los primeros segundos
    if (!c.chatListo && intentos++ < 8) {
      _reintento = Timer(const Duration(seconds: 5), () {
        if (mounted) _nuevo();
      });
      return;
    }
    final ms = await c.celulares();
    final cod = await c.codigoCelular();
    if (!mounted) return;
    setState(() {
      cargando = false;
      codigo = cod ?? '';
      error = cod == null;
      moviles = ms?.length ?? -1;
    });
    if (cod == null) return;
    _vence = Timer(const Duration(minutes: 10), () {
      _mirar?.cancel();
      if (mounted) setState(() => codigo = '');
    });
    // cuando un celular usa el código, el QR ya no sirve: avisa y ofrece uno nuevo
    _mirar = Timer.periodic(const Duration(seconds: 10), (_) async {
      if (!c.pestanaVisible) return;
      final l = await c.celulares();
      if (!mounted || l == null) return;
      if (moviles >= 0 && l.length > moviles) {
        _mirar?.cancel();
        _vence?.cancel();
        setState(() {
          listo = true;
          codigo = '';
        });
      }
      moviles = l.length;
    });
  }

  @override
  Widget build(BuildContext context) {
    Widget nuevo() => TextButton.icon(
          onPressed: _nuevo,
          icon: const Icon(Icons.refresh, size: 16),
          label: Text(nt('m_nuevo')),
        );
    Widget cuerpo;
    if (cargando) {
      cuerpo = const SizedBox(
          height: 60, child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
    } else if (listo) {
      cuerpo = Column(children: [
        Text(nt('m_listo'), style: const TextStyle(color: _kVerde)),
        nuevo(),
      ]);
    } else if (codigo.isEmpty) {
      cuerpo = Column(children: [
        Text(error ? nt('m_error') : nt('m_vencido'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: _kGris)),
        nuevo(),
      ]);
    } else {
      cuerpo = Column(children: [
        Obx(() {
          // el celular abre la misma conversación que tiene abierta la PC
          final s = c.salaAbierta.value;
          final dato =
              '$kNervaCentral/taller/#c=$codigo${s.isEmpty ? '' : '&s=${Uri.encodeComponent(s)}'}';
          return Container(
            color: Colors.white,
            padding: const EdgeInsets.all(6),
            child: QrImageView(
                backgroundColor: Colors.white,
                data: dato,
                version: QrVersions.auto,
                size: 136,
                gapless: false),
          );
        }),
        const SizedBox(height: 4),
        SelectableText('${codigo.substring(0, 4)} ${codigo.substring(4)}',
            style: const TextStyle(
                fontSize: 15, letterSpacing: 2, fontWeight: FontWeight.w600)),
        Text(nt('m_vence'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11, color: _kGris)),
      ]);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          const Icon(Icons.smartphone, size: 16, color: _kAzul),
          const SizedBox(width: 6),
          Expanded(child: Text(nt('m_panel'), style: const TextStyle(fontSize: 12))),
        ]),
        const SizedBox(height: 6),
        cuerpo,
        TextButton(
          onPressed: () => dialogoCelular(tecnico: false),
          child: Text(
              moviles > 0 ? '${nt('m_vinculados')} ($moviles)' : nt('m_vinculados'),
              style: const TextStyle(fontSize: 12)),
        ),
      ]),
    );
  }
}

/// Taller: abrir una garantía con el VIN del vehículo (solo el VIN: la ven todos los técnicos de Nerva).
void dialogoGarantia() {
  final c = NervaChat.i;
  final ctrl = TextEditingController();
  var error = '';
  var enviando = false;
  gFFI.dialogManager.show((setState, close, context) {
    final vin = nervaNormVin(ctrl.text);
    Future<void> abrir() async {
      final v = nervaNormVin(ctrl.text);
      if (!nervaVinValido(v)) {
        setState(() => error = nt('g_vinMalo'));
        return;
      }
      setState(() {
        enviando = true;
        error = '';
      });
      final r = await c.crearGarantia(v, '');
      if (r.startsWith('g:')) {
        close();
        abrirPestanaChat(sala: r);
      } else {
        setState(() {
          enviando = false;
          error = r == 'vin' ? nt('g_vinMalo') : nt('g_error');
        });
      }
    }

    return CustomAlertDialog(
      title: Text(nt('g_nueva')),
      content: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 440, maxWidth: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(nt('g_ayuda')),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              decoration: BoxDecoration(
                  color: _kAmbar.withOpacity(0.08),
                  border: const Border(
                      left: BorderSide(color: _kAmbar, width: 3))),
              child: Text(nt('g_requisitos')),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: ctrl,
              autofocus: true,
              maxLength: 24,
              style: _kEstiloVin.copyWith(fontSize: 18),
              inputFormatters: [
                TextInputFormatter.withFunction(
                    (_, v) => v.copyWith(text: v.text.toUpperCase())),
              ],
              decoration: InputDecoration(
                labelText: 'VIN',
                counterText: '${vin.length}/17',
                counterStyle: TextStyle(
                    color: nervaVinValido(vin) ? _kVerde : _kGris),
                errorText: error.isEmpty ? null : error,
              ),
              onChanged: (_) => setState(() => error = ''),
              onSubmitted: (_) => abrir(),
            ),
          ],
        ),
      ),
      actions: [
        dialogButton(nt('cancelar'), onPressed: close, isOutline: true),
        dialogButton(nt('g_abrir'), onPressed: enviando ? null : abrir),
      ],
      onSubmit: abrir,
      onCancel: close,
    );
  });
}

/// QR para usar el chat en el celular y los celulares ya vinculados.
/// Taller: app web /taller/ (chat con los técnicos y garantías). Técnico: app web /equipo/ con su cuenta, sin la clave.
void dialogoCelular({required bool tecnico}) {
  final c = NervaChat.i;
  var codigo = '';
  var cargando = true;
  var error = '';
  var moviles = <Map<String, dynamic>>[];
  var iniciado = false;
  gFFI.dialogManager.show((setState, close, context) {
    Future<void> nuevo() async {
      setState(() {
        cargando = true;
        error = '';
      });
      final cod = tecnico ? await c.codigoCelularTecnico() : await c.codigoCelular();
      final ms = tecnico ? await c.celularesTecnico() : await c.celulares();
      setState(() {
        cargando = false;
        codigo = cod ?? '';
        if (cod == null) error = tecnico ? nt('tc_error') : nt('m_error');
        if (ms != null) moviles = ms;
      });
    }

    Future<void> quitar(String mid) async {
      if (tecnico) {
        await c.quitarCelularTecnico(mid);
      } else {
        await c.quitarCelular(mid);
      }
      final ms = tecnico ? await c.celularesTecnico() : await c.celulares();
      if (ms != null) setState(() => moviles = ms);
    }

    if (!iniciado) {
      iniciado = true;
      Future.microtask(nuevo);
    }
    final tenue = Theme.of(context).hintColor;
    final web = kNervaCentral.replaceFirst(RegExp(r'^https?://'), '');
    final app = tecnico ? 'equipo' : 'taller';
    return CustomAlertDialog(
      title: Text(tecnico ? nt('t_chatCelular') : nt('m_movil')),
      contentBoxConstraints:
          const BoxConstraints(minWidth: 480, maxWidth: 480, maxHeight: 600),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(tecnico ? nt('tc_ayuda') : nt('m_ayuda')),
            const SizedBox(height: 14),
            Center(
              child: SizedBox(
                width: 210,
                height: 210,
                child: cargando
                    ? const Center(child: CircularProgressIndicator())
                    : codigo.isEmpty
                        ? Center(
                            child: Text(error,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.red)))
                        : Container(
                            color: Colors.white,
                            padding: const EdgeInsets.all(8),
                            child: QrImageView(
                                backgroundColor: Colors.white,
                                data: '$kNervaCentral/$app/#c=$codigo',
                                version: QrVersions.auto,
                                size: 194,
                                gapless: false),
                          ),
              ),
            ),
            if (codigo.isNotEmpty) ...[
              const SizedBox(height: 10),
              Center(
                child: SelectableText(
                    '${codigo.substring(0, 4)} ${codigo.substring(4)}',
                    style: const TextStyle(
                        fontSize: 22, letterSpacing: 3, fontWeight: FontWeight.w600)),
              ),
              Center(
                child: Text(nt('m_vence'), style: TextStyle(fontSize: 12, color: tenue)),
              ),
              const SizedBox(height: 6),
              Center(
                child: Text(
                    (tecnico ? nt('tc_manual') : nt('m_manual'))
                        .replaceAll('{url}', '$web/$app'),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: tenue)),
              ),
            ],
            const SizedBox(height: 18),
            Text(nt('m_vinculados'), style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            if (moviles.isEmpty) Text(nt('m_ninguno'), style: TextStyle(color: tenue)),
            ...moviles.map((m) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.smartphone),
                  title: Text(m['nombre']?.toString() ?? ''),
                  subtitle: Text('${nt('m_usado')} ${nervaHaceCuanto(m['ultimo'])}'),
                  trailing: TextButton(
                      onPressed: () => quitar(m['n']?.toString() ?? ''),
                      child: Text(nt('m_quitar'))),
                )),
          ],
        ),
      ),
      actions: [
        dialogButton(nt('m_nuevo'), onPressed: cargando ? null : nuevo, isOutline: true),
        dialogButton(nt('t_cerrar'), onPressed: close),
      ],
      onCancel: close,
    );
  });
}

Widget _globoN(int n) => Container(
      constraints: const BoxConstraints(minWidth: 18),
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
          color: _kAzul, borderRadius: BorderRadius.circular(9)),
      child: Text('$n',
          style: const TextStyle(color: Colors.white, fontSize: 11)),
    );

// NERVA DESK: buscador del chat del técnico (talleres, IDs y VIN). Fuera del widget, así sobrevive si se redibuja.
final _ctrlFiltroChat = TextEditingController();
final _filtroChat = ''.obs;

// NERVA DESK: talleres con sus garantías plegadas (IDs separados por coma). Queda guardado en la PC.
const String _kOptGarPlegados = 'nerva-gar-plegados';
final _garPlegados = (() {
  try {
    return bind.mainGetLocalOption(key: _kOptGarPlegados);
  } catch (_) {
    return '';
  }
})()
    .obs;

void _alternarPlegado(String id) {
  final p = _garPlegados.value.split(',').where((x) => x.isNotEmpty).toSet();
  if (!p.remove(id)) p.add(id);
  _garPlegados.value = p.join(',');
  unawaited(bind.mainSetLocalOption(key: _kOptGarPlegados, value: _garPlegados.value));
}

Widget _chipNueva() => Container(
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      alignment: Alignment.center,
      decoration: BoxDecoration(
          color: _kAmbar, borderRadius: BorderRadius.circular(9)),
      child: Text(nt('g_chipNueva'),
          style: const TextStyle(
              color: Colors.black, fontSize: 11, fontWeight: FontWeight.w600)),
    );

class _Lateral extends StatelessWidget {
  const _Lateral({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final c = NervaChat.i;
    return Column(children: [
      SizedBox(
        height: 48,
        child: Row(children: [
          const SizedBox(width: 14),
          const Text('Chat',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const Spacer(),
          PopupMenuButton<String>(
            tooltip: nt('t_nueva'),
            icon: const Icon(Icons.add_comment_outlined, size: 20),
            itemBuilder: (_) => [
              ...c.tecnicos
                  .where((t) => t['usuario'] != c.yo['usuario'])
                  .map((t) => PopupMenuItem(
                      value: 'd:${t['usuario']}',
                      child: Text('${nt('t_privado')}${t['nombre']}'))),
              PopupMenuItem(value: 'canal', child: Text(nt('t_canalNuevo'))),
              PopupMenuItem(value: 'taller', child: Text(nt('t_chatTaller'))),
            ],
            onSelected: (v) => _nueva(context, v),
          ),
          const SizedBox(width: 4),
        ]),
      ),
      Divider(height: 1, color: Colors.grey.withOpacity(0.25)),
      // buscador: talleres (nombre o ID) y garantías (VIN, taller o ID)
      Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
        child: TextField(
          controller: _ctrlFiltroChat,
          onChanged: (t) => _filtroChat.value = t,
          style: const TextStyle(fontSize: 13),
          decoration: InputDecoration(
            isDense: true,
            hintText: nt('c_buscar'),
            prefixIcon: const Icon(Icons.search, size: 18),
            prefixIconConstraints: const BoxConstraints(minWidth: 34),
            suffixIconConstraints: const BoxConstraints(minWidth: 30),
            suffixIcon: Obx(() => _filtroChat.value.isEmpty
                ? const SizedBox.shrink()
                : InkWell(
                    onTap: () {
                      _ctrlFiltroChat.clear();
                      _filtroChat.value = '';
                    },
                    child: const Icon(Icons.close, size: 16))),
            contentPadding: const EdgeInsets.symmetric(vertical: 9),
            border:
                OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          ),
        ),
      ),
      Expanded(
        child: Obx(() {
          final n = NervaDesk.i;
          final abierta = c.salaAbierta.value;
          final q = _filtroChat.value.trim().toLowerCase();
          final qId = q.replaceAll(' ', '');
          bool coincide(Map<String, dynamic> s) =>
              q.isEmpty ||
              [s['titulo'], s['taller'], s['vin']]
                  .any((x) => (x ?? '').toString().toLowerCase().contains(q)) ||
              (qId.isNotEmpty && (s['id'] ?? '').toString().contains(qId));
          final equipo = c.salas
              .where((s) => s['tipo'] != 'taller' && s['tipo'] != 'garantia')
              .toList();
          // los demás técnicos con los que todavía no hay privado: tocándolos se abre
          final yoU = c.yo['usuario']?.toString() ?? '';
          String privadoCon(dynamic u) => 'd:${([yoU, u.toString()]..sort()).join('+')}';
          final otrosTec = yoU.isEmpty
              ? <Map<String, dynamic>>[]
              : c.tecnicos
                  .where((t) =>
                      t['usuario'] != yoU &&
                      !c.salas.any((s) => s['sala'] == privadoCon(t['usuario'])))
                  .map((t) => <String, dynamic>{
                        'sala': privadoCon(t['usuario']),
                        'tipo': 'directo',
                        'titulo': t['nombre'],
                        'ultTexto': nt('t_escribile'),
                        'nuevoPrivado': t['usuario'],
                      })
                  .toList();
          final talleres = c.salas
              .where((s) => s['tipo'] == 'taller' && coincide(s))
              .toList();
          // contactos: los equipos registrados con los que todavía no hay conversación
          final conConv = c.salas
              .where((s) => s['tipo'] == 'taller')
              .map((s) => s['id']?.toString())
              .toSet();
          final ahora = DateTime.now().millisecondsSinceEpoch;
          final contactos = n.agenda.entries
              .where((e) => !conConv.contains(e.key))
              .map((e) => <String, dynamic>{
                    'sala': 't:${e.key}',
                    'tipo': 'taller',
                    'titulo': (e.value['nombre'] ?? '').toString(),
                    'id': e.key,
                    'ultTexto': nt('c_sinMensajes'),
                    'enLinea': ahora - (n.vistos[e.key] ?? 0) < 75000,
                  })
              .where(coincide)
              .toList()
            ..sort((a, b) => a['titulo']
                .toString()
                .toLowerCase()
                .compareTo(b['titulo'].toString().toLowerCase()));
          // garantías agrupadas por el taller que las abrió (c.salas ya viene con la última novedad primero)
          final grupos = <String, List<Map<String, dynamic>>>{};
          for (final s in c.salas.where((s) => s['tipo'] == 'garantia')) {
            if (coincide(s)) (grupos[s['id']?.toString() ?? ''] ??= []).add(s);
          }
          // plegados: solo el encabezado del taller (mientras se busca, todo desplegado)
          final plegados = _garPlegados.value.split(',').toSet();
          final slGar = grupos.values
              .expand((xs) => xs)
              .fold<int>(0, (a, s) => a + ((s['sinLeer'] as num?)?.toInt() ?? 0));
          return ListView(children: [
            if (q.isEmpty) ...[
              _seccion(nt('t_equipo')),
              ...equipo.map((s) => _item(s, abierta)),
              ...otrosTec.map((s) => _item(s, abierta)),
            ],
            _seccion(nt('t_talleres')),
            if (talleres.isEmpty && contactos.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
                child: Text(
                    q.isEmpty
                        ? nt('t_sinConvTalleres')
                        : nt('e_sinResultados')
                            .replaceAll('{q}', _filtroChat.value.trim()),
                    style: const TextStyle(fontSize: 12, color: _kGris)),
              ),
            ...talleres.map((s) => _item(s, abierta)),
            ...contactos.map((s) => _item(s, abierta)),
            if (grupos.isNotEmpty) _seccion(nt('t_garantias'), n: slGar),
            for (final g in grupos.entries) ...[
              _grupoTaller(g.key, g.value, q.isEmpty && plegados.contains(g.key)),
              if (q.isNotEmpty || !plegados.contains(g.key))
                ...g.value.map((s) => _item(s, abierta, enGrupo: true)),
            ],
          ]);
        }),
      ),
    ]);
  }

  Widget _seccion(String t, {int n = 0}) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
        child: Row(children: [
          Text(t.toUpperCase(),
              style: const TextStyle(
                  fontSize: 11, letterSpacing: 0.6, color: _kGris)),
          if (n > 0) _globoN(n).marginOnly(left: 8),
        ]),
      );

  /// Encabezado de las garantías de un taller (el que las abrió). Tocándolo se pliega o despliega; muestra cuántas
  /// garantías tiene y la suma de lo sin leer de todas.
  Widget _grupoTaller(String id, List<Map<String, dynamic>> xs, bool plegado) {
    final s = xs.first;
    final nombre = (s['taller'] ?? '').toString();
    final sl = xs.fold<int>(0, (a, x) => a + ((x['sinLeer'] as num?)?.toInt() ?? 0));
    final nuevas = xs.any((x) => x['nueva'] == true);
    return InkWell(
      onTap: () => _alternarPlegado(id),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 8, 14, 4),
        child: Row(children: [
          Icon(plegado ? Icons.chevron_right : Icons.expand_more,
              size: 18, color: _kGris),
          const SizedBox(width: 2),
          _punto(s['enLinea'] == true ? _kVerde : Colors.grey.withOpacity(0.5)),
          const SizedBox(width: 8),
          Expanded(
            child: Row(children: [
              Flexible(
                child: Text(nombre.isEmpty ? 'ID ${_idBonito(id)}' : nombre,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600)),
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: '${xs.length} ${nt('g_cantidad')}',
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.verified_user_outlined,
                      size: 12, color: _kGris),
                  Text(' ${xs.length}',
                      style: const TextStyle(fontSize: 11, color: _kGris)),
                ]),
              ),
            ]),
          ),
          if (nombre.isNotEmpty)
            Text(_idBonito(id),
                style: const TextStyle(fontSize: 11, color: _kGris)),
          if (plegado && nuevas) _chipNueva().marginOnly(left: 6),
          if (sl > 0) _globoN(sl).marginOnly(left: 6),
        ]),
      ),
    );
  }

  /// Una conversación de la lista. enGrupo: una garantía debajo de su taller (se muestra solo el VIN).
  Widget _item(Map<String, dynamic> s, String abierta, {bool enGrupo = false}) {
    final c = NervaChat.i;
    final sala = s['sala'].toString();
    final sl = (s['sinLeer'] as num?)?.toInt() ?? 0;
    Widget lead;
    if (enGrupo) {
      lead = const Icon(Icons.verified_user_outlined, size: 14, color: _kAzul);
    } else if (s['tipo'] == 'taller' || s['tipo'] == 'garantia') {
      lead = _punto(s['enLinea'] == true ? _kVerde : Colors.grey.withOpacity(0.5));
    } else if (s['tipo'] == 'directo') {
      final t = c.tecnicos.firstWhereOrNull((t) => t['nombre'] == s['titulo']);
      final e = t?['estado'];
      lead = _punto(e == 'disponible'
          ? _kVerde
          : e == 'ocupado'
              ? _kAmbar
              : Colors.grey.withOpacity(0.5));
    } else {
      lead = const SizedBox(width: 8);
    }
    final tit = enGrupo ? (s['vin'] ?? s['titulo']) : s['titulo'];
    return InkWell(
      onTap: () => s['nuevoPrivado'] != null
          ? _abrirPrivado(s['nuevoPrivado'].toString())
          : c.abrir(sala),
      child: Container(
        color: sala == abierta ? _kAzul.withOpacity(0.14) : null,
        padding: EdgeInsets.fromLTRB(enGrupo ? 30 : 14, 8, 14, 8),
        child: Row(children: [
          lead,
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tit?.toString() ?? sala,
                    overflow: TextOverflow.ellipsis,
                    style: (enGrupo ? _kEstiloVin : const TextStyle()).copyWith(
                        fontWeight:
                            sl > 0 ? FontWeight.w600 : FontWeight.normal)),
                Text(
                    (s['ultTexto']?.toString() ?? '').isEmpty && enGrupo
                        ? nt('c_sinMensajes')
                        : s['ultTexto']?.toString() ?? '',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: _kGris)),
              ],
            ),
          ),
          if (s['tipo'] == 'directo' && !enGrupo)
            IconButton(
              tooltip: nt('t_llamar'),
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.call_outlined, size: 18, color: _kVerde),
              onPressed: () {
                final yoU = c.yo['usuario']?.toString() ?? '';
                final u = s['nuevoPrivado']?.toString() ??
                    (sala.startsWith('d:')
                        ? sala.substring(2).split('+').firstWhere((x) => x != yoU, orElse: () => '')
                        : '');
                if (u.isNotEmpty) NervaLlamadas.i.llamar(u);
              },
            ),
          const SizedBox(width: 6),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(_hora(s['ult']),
                  style: const TextStyle(fontSize: 11, color: _kGris)),
              if (s['nueva'] == true)
                _chipNueva().marginOnly(top: 3)
              else if (sl > 0)
                _globoN(sl).marginOnly(top: 3),
            ],
          ),
        ]),
      ),
    );
  }

  Future<void> _abrirPrivado(String usuario) async {
    final sala = await NervaChat.i.privado(usuario);
    if (sala != null) NervaChat.i.abrir(sala);
  }

  Future<void> _nueva(BuildContext context, String v) async {
    final c = NervaChat.i;
    if (v.startsWith('d:')) {
      final sala = await c.privado(v.substring(2));
      if (sala != null) c.abrir(sala);
      return;
    }
    if (v == 'canal') {
      final ctrl = TextEditingController();
      gFFI.dialogManager.show((setState, close, context) {
        Future<void> crear() async {
          final nombre = ctrl.text.trim();
          if (nombre.isEmpty) return;
          close();
          final sala = await c.canal(nombre);
          if (sala != null) c.abrir(sala);
        }

        return CustomAlertDialog(
          title: Text(nt('t_canalNuevo')),
          content: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 380),
            child: TextField(
              controller: ctrl,
              autofocus: true,
              maxLength: 40,
              decoration: InputDecoration(labelText: nt('t_nombreCanal')),
              onSubmitted: (_) => crear(),
            ),
          ),
          actions: [
            dialogButton(nt('cancelar'), onPressed: close, isOutline: true),
            dialogButton(nt('t_abrir'), onPressed: crear),
          ],
          onSubmit: crear,
          onCancel: close,
        );
      });
      return;
    }
    // chat con un taller: de la agenda o por ID
    final n = NervaDesk.i;
    unawaited(n.cargarAgenda());
    final ctrl = TextEditingController();
    gFFI.dialogManager.show((setState, close, context) {
      void ir(String id) {
        close();
        c.abrir('t:${id.replaceAll(' ', '')}');
      }

      return CustomAlertDialog(
        title: Text(nt('t_chatTaller')),
        contentBoxConstraints:
            const BoxConstraints(minWidth: 460, maxWidth: 460, maxHeight: 440),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: ctrl,
            decoration: InputDecoration(labelText: nt('t_idNerva')),
            onSubmitted: (t) {
              if (RegExp(r'^\d{6,12}$').hasMatch(t.replaceAll(' ', ''))) ir(t);
            },
          ),
          const SizedBox(height: 8),
          Flexible(
            child: Obx(() {
              final filas = n.agenda.entries.toList()
                ..sort((a, b) => (a.value['nombre'] ?? '')
                    .toString()
                    .toLowerCase()
                    .compareTo((b.value['nombre'] ?? '').toString().toLowerCase()));
              return ListView(
                shrinkWrap: true,
                children: filas
                    .map((f) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(f.value['nombre']?.toString() ?? ''),
                          subtitle: Text('ID ${_idBonito(f.key)}'),
                          onTap: () => ir(f.key),
                        ))
                    .toList(),
              );
            }),
          ),
        ]),
        actions: [
          dialogButton(nt('cancelar'), onPressed: close, isOutline: true),
          dialogButton(nt('t_abrir'), onPressed: () {
            if (RegExp(r'^\d{6,12}$').hasMatch(ctrl.text.replaceAll(' ', ''))) {
              ir(ctrl.text);
            }
          }),
        ],
        onCancel: close,
      );
    });
  }
}

class _Conversacion extends StatefulWidget {
  final String sala;
  const _Conversacion({Key? key, required this.sala}) : super(key: key);

  @override
  State<_Conversacion> createState() => _ConversacionState();
}

class _ConversacionState extends State<_Conversacion> {
  final NervaChat c = NervaChat.i;
  final _texto = TextEditingController();
  final _foco = FocusNode();
  final Set<int> _originales = {};
  bool _arrastrando = false;

  String get sala => widget.sala;
  // técnico mirando la conversación con un taller (del lado del taller, sala = usuario del técnico)
  bool get esTaller => c.esTecnico && sala.startsWith('t:');
  // garantía: el técnico la ve como g:<ID>:<VIN>; el taller, como g:<VIN>
  bool get esGarantiaTec => c.esTecnico && sala.startsWith('g:');
  bool get esGarantiaTaller => !c.esTecnico && sala.startsWith('g:');
  String get idTaller => esTaller
      ? sala.substring(2)
      : esGarantiaTec
          ? sala.split(':')[1]
          : '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _foco.requestFocus();
    });
  }

  @override
  void dispose() {
    _texto.dispose();
    _foco.dispose();
    super.dispose();
  }

  Map<String, dynamic>? get _info =>
      c.salas.firstWhereOrNull((s) => s['sala'] == sala);

  Future<void> _enviar() async {
    final t = _texto.text.trim();
    if (t.isEmpty) return;
    _texto.clear();
    if (!await c.enviar(sala, t)) {
      _texto.text = t;
      showToast(nt('noEnviado'));
    }
  }

  /// Pegar (Ctrl+V o botón derecho → Pegar): el texto como siempre; si no hay texto y hay una imagen (una captura,
  /// una foto copiada), muestra la imagen y pregunta si se manda.
  Future<void> _pegar() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    final t = d?.text ?? '';
    if (t.isNotEmpty) {
      _insertar(t);
      return;
    }
    final ruta = await nervaImagenPegada();
    if (ruta != null && mounted) _confirmarImagen(ruta);
  }

  void _insertar(String t) {
    final v = _texto.value;
    final s = v.selection.isValid
        ? v.selection
        : TextSelection.collapsed(offset: v.text.length);
    var nuevo = v.text.replaceRange(s.start, s.end, t);
    var pos = s.start + t.length;
    if (nuevo.length > 2000) {
      nuevo = nuevo.substring(0, 2000);
      if (pos > 2000) pos = 2000;
    }
    _texto.value = TextEditingValue(
        text: nuevo, selection: TextSelection.collapsed(offset: pos));
    _foco.requestFocus();
  }

  void _confirmarImagen(String ruta) {
    final salaI = sala;
    void borrar() => File(ruta).delete().then((_) {}, onError: (_) {});
    gFFI.dialogManager.show((setState, close, context) {
      void enviar() {
        close();
        c.subirArchivos(salaI, [ruta]).whenComplete(borrar);
      }

      void cancelar() {
        close();
        borrar();
      }

      return CustomAlertDialog(
        title: Text(nt('pegar_titulo')),
        content: ConstrainedBox(
          constraints: const BoxConstraints(
              minWidth: 320, maxWidth: 480, maxHeight: 360),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Image.file(File(ruta), fit: BoxFit.contain),
          ),
        ),
        actions: [
          dialogButton(nt('cancelar'), onPressed: cancelar, isOutline: true),
          dialogButton(nt('enviar'), onPressed: enviar),
        ],
        onSubmit: enviar,
        onCancel: cancelar,
      );
    });
  }

  Future<void> _adjuntar() async {
    final r = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (r == null) return;
    await c.subirArchivos(sala, r.files.map((f) => f.path).whereType<String>().toList());
  }

  @override
  Widget build(BuildContext context) {
    return DropTarget(
      onDragEntered: (_) => setState(() => _arrastrando = true),
      onDragExited: (_) => setState(() => _arrastrando = false),
      onDragDone: (d) {
        setState(() => _arrastrando = false);
        c.subirArchivos(sala, d.files.map((f) => f.path).toList());
      },
      child: Container(
        decoration: _arrastrando
            ? BoxDecoration(border: Border.all(color: _kAzul, width: 2))
            : null,
        child: Column(children: [
          _cabecera(context),
          Divider(height: 1, color: Colors.grey.withOpacity(0.25)),
          Expanded(child: _lista()),
          Obx(() => Column(
                children: c.subidas.entries
                    .map((e) => Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                          child: Row(children: [
                            Expanded(
                                child: Text(
                                    '${nt('subiendo')} ${e.key.split('\u0000').first}',
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12, color: _kGris))),
                            SizedBox(
                                width: 120,
                                child: LinearProgressIndicator(value: e.value)),
                          ]),
                        ))
                    .toList(),
              )),
          _redactar(),
        ]),
      ),
    );
  }

  Widget _cabecera(BuildContext context) {
    return Obx(() {
      String titulo;
      String sub = '';
      Color? colorSub;
      final acciones = <Widget>[];
      if (!c.esTecnico) {
        // con un técnico (sala = su usuario) o una garantía (sala = g:<VIN>, con el técnico que la atiende)
        final g = esGarantiaTaller
            ? c.garantias.firstWhereOrNull((g) => 'g:${g['vin']}' == sala)
            : null;
        final Object? u = esGarantiaTaller ? (g == null ? null : g['tecnico']) : sala;
        final t = NervaDesk.i.tecnicosTaller.firstWhereOrNull((t) => t['usuario'] == u);
        final e = t?['estado']?.toString() ?? 'fuera';
        if (esGarantiaTaller) {
          titulo = '${nt('g_una')} · VIN ${sala.substring(2)}';
          sub = t == null
              ? nt('g_todos')
              : '${nervaNombreTec(t)} · ${nervaEstadoTec(e)}';
        } else {
          titulo = t == null ? nt('chatTitulo') : nervaNombreTec(t);
          sub = nervaEstadoTec(e);
        }
        colorSub = t == null
            ? null
            : e == 'disponible'
                ? _kVerde
                : e == 'ocupado'
                    ? _kAmbar
                    : _kGris;
      } else {
        final s = _info;
        titulo = s?['titulo']?.toString() ??
            (esTaller ? 'ID ${_idBonito(idTaller)}' : sala);
        if (esTaller || esGarantiaTec) {
          final linea = s?['enLinea'] == true ? nt('t_enLinea') : nt('t_fuera');
          sub = esGarantiaTec
              ? '${nt('t_garantia')} · ${s?['taller']?.toString() ?? 'ID ${_idBonito(idTaller)}'} · $linea'
              : 'ID ${_idBonito(idTaller)} · $linea';
          acciones.add(ElevatedButton.icon(
            onPressed: () => connect(context, idTaller),
            icon: const Icon(Icons.desktop_windows_outlined, size: 16),
            label: Text(nt('t_conectar')),
          ));
        }
        if (s?['tipo'] == 'directo') {
          final yoU = c.yo['usuario']?.toString() ?? '';
          final otroU = sala.startsWith('d:')
              ? sala.substring(2).split('+').firstWhereOrNull((x) => x != yoU)
              : null;
          if (otroU != null) {
            acciones.add(IconButton(
              tooltip: nt('t_llamar'),
              icon: const Icon(Icons.call_outlined, size: 20, color: _kVerde),
              onPressed: () => NervaLlamadas.i.llamar(otroU),
            ));
          }
          final t = c.tecnicos.firstWhereOrNull((t) => t['nombre'] == s?['titulo']);
          final e = t?['estado']?.toString() ?? 'fuera';
          sub = e == 'disponible'
              ? nt('t_disponible')
              : e == 'ocupado'
                  ? nt('t_ocupado')
                  : nt('t_desconectado');
        }
        // menú ⋮: corregir el VIN (garantía), restablecer el chat (taller) y eliminar la conversación (las que
        // existen, menos el canal General)
        final menu = <PopupMenuEntry<String>>[
          if (esGarantiaTec && s != null)
            PopupMenuItem(value: 'vin', child: Text(nt('t_corregirVin'))),
          if (esTaller)
            PopupMenuItem(value: 'rest', child: Text(nt('t_restablecer'))),
          if (s != null && sala != 'c:general')
            PopupMenuItem(
                value: 'borrar',
                child: Text(nt('t_borrarConv'),
                    style: const TextStyle(color: Colors.redAccent))),
        ];
        if (menu.isNotEmpty) {
          acciones.add(PopupMenuButton<String>(
            tooltip: '',
            icon: const Icon(Icons.more_vert, size: 18),
            itemBuilder: (_) => menu,
            onSelected: (v) => _accion(v, s),
          ));
        }
      }
      return Container(
        height: 56,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(titulo,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                if (sub.isNotEmpty)
                  Row(children: [
                    if (colorSub != null) _punto(colorSub).marginOnly(right: 6),
                    Flexible(
                        child: Text(sub,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, color: _kGris))),
                  ]),
              ],
            ),
          ),
          ...acciones,
        ]),
      );
    });
  }

  Future<void> _accion(String v, Map<String, dynamic>? s) async {
    if (v == 'rest') {
      if (await c.restablecer(idTaller)) showToast(nt('t_restablecido'));
    } else if (v == 'vin') {
      _dialogoVin(s?['vin']?.toString() ?? sala.split(':').last);
    } else if (v == 'borrar') {
      _dialogoBorrar(s);
    }
  }

  /// Corregir el VIN de la garantía abierta: la conversación, las fotos y los videos (y la carpeta del Drive) pasan
  /// al VIN nuevo; el taller ve el cambio en la conversación.
  void _dialogoVin(String actual) {
    final salaVieja = sala;
    final ctrl = TextEditingController(text: actual);
    var error = '';
    var enviando = false;
    gFFI.dialogManager.show((setState, close, context) {
      final vin = nervaNormVin(ctrl.text);
      Future<void> guardar() async {
        final v = nervaNormVin(ctrl.text);
        if (!nervaVinValido(v)) {
          setState(() => error = nt('g_vinMalo'));
          return;
        }
        if (v == actual) {
          close();
          return;
        }
        setState(() {
          enviando = true;
          error = '';
        });
        final r = await c.corregirVin(salaVieja, v);
        if (r.startsWith('g:')) {
          close();
          showToast(nt('t_vinCorregido'));
        } else {
          setState(() {
            enviando = false;
            error = r == 'vin'
                ? nt('g_vinMalo')
                : r == 'existe'
                    ? nt('t_vinExiste')
                    : nt('g_error');
          });
        }
      }

      return CustomAlertDialog(
        title: Text(nt('t_corregirVin')),
        content: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 440, maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(nt('t_vinAyuda')),
              const SizedBox(height: 10),
              TextField(
                controller: ctrl,
                autofocus: true,
                maxLength: 24,
                style: _kEstiloVin.copyWith(fontSize: 18),
                inputFormatters: [
                  TextInputFormatter.withFunction(
                      (_, v) => v.copyWith(text: v.text.toUpperCase())),
                ],
                decoration: InputDecoration(
                  labelText: 'VIN',
                  counterText: '${vin.length}/17',
                  counterStyle: TextStyle(
                      color: nervaVinValido(vin) ? _kVerde : _kGris),
                  errorText: error.isEmpty ? null : error,
                ),
                onChanged: (_) => setState(() => error = ''),
                onSubmitted: (_) => guardar(),
              ),
            ],
          ),
        ),
        actions: [
          dialogButton(nt('cancelar'), onPressed: close, isOutline: true),
          dialogButton(nt('t_guardar'), onPressed: enviando ? null : guardar),
        ],
        onSubmit: guardar,
        onCancel: close,
      );
    });
  }

  /// Eliminar la conversación abierta (para todos; los archivos quedan en el Drive).
  void _dialogoBorrar(Map<String, dynamic>? s) {
    final salaB = sala;
    final tipo = s?['tipo']?.toString() ?? '';
    final txt = tipo == 'garantia'
        ? nt('t_borrarGarTxt').replaceAll('{vin}', s?['vin']?.toString() ?? '')
        : tipo == 'taller'
            ? nt('t_borrarTallerTxt')
                .replaceAll('{taller}', s?['titulo']?.toString() ?? '')
            : nt('t_borrarEquipoTxt');
    var enviando = false;
    gFFI.dialogManager.show((setState, close, context) {
      Future<void> borrar() async {
        if (enviando) return;
        setState(() => enviando = true);
        final ok = await c.borrar(salaB);
        close();
        showToast(ok ? nt('t_borrada') : nt('g_error'));
      }

      return CustomAlertDialog(
        title: Text(nt('t_borrarConv')),
        content: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 400, maxWidth: 440),
          child: Text(txt),
        ),
        actions: [
          dialogButton(nt('cancelar'), onPressed: close, isOutline: true),
          dialogButton(nt('t_eliminar'), onPressed: enviando ? null : borrar),
        ],
        onSubmit: borrar,
        onCancel: close,
      );
    });
  }

  Widget _lista() {
    return Obx(() {
      final ms = c.mensajes(sala).toList();
      final otros = c.leidoOtros[sala] ?? 0;
      if (ms.isEmpty) {
        String t;
        if (!c.esTecnico) {
          t = esGarantiaTaller
              ? '${nt('g_requisitos')}\n\n${nt('g_vacia')}'
              : nt('chatAyuda');
        } else if (esTaller && c.conChat[sala] == false) {
          t = nt('t_sinChat');
        } else {
          t = nt('t_vacio');
        }
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Text(t,
                textAlign: TextAlign.center,
                style: const TextStyle(color: _kGris)),
          ),
        );
      }
      return ListView.builder(
        reverse: true,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        itemCount: ms.length,
        itemBuilder: (context, i) {
          final idx = ms.length - 1 - i;
          final m = ms[idx];
          final d = DateTime.fromMillisecondsSinceEpoch((m['t'] as num).toInt());
          DateTime? dPrev;
          if (idx > 0) {
            dPrev = DateTime.fromMillisecondsSinceEpoch((ms[idx - 1]['t'] as num).toInt());
          }
          final nuevoDia = dPrev == null ||
              dPrev.year != d.year ||
              dPrev.month != d.month ||
              dPrev.day != d.day;
          return Column(children: [
            if (nuevoDia) _separador(d),
            _burbuja(m, otros),
          ]);
        },
      );
    });
  }

  Widget _separador(DateTime d) {
    final hoy = DateTime.now();
    final ayer = hoy.subtract(const Duration(days: 1));
    bool igual(DateTime a, DateTime b) =>
        a.year == b.year && a.month == b.month && a.day == b.day;
    final t = igual(d, hoy)
        ? nt('hoy')
        : igual(d, ayer)
            ? nt('ayer')
            : '${_dos(d.day)}/${_dos(d.month)}/${d.year}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Text(t, style: const TextStyle(fontSize: 12, color: _kGris)),
    );
  }

  Widget _burbuja(Map<String, dynamic> m, int leidoOtros) {
    final tec = c.esTecnico;
    final de = m['de']?.toString() ?? '';
    final mio = tec ? de == c.yo['usuario']?.toString() : de == 'taller';
    final n = (m['n'] as num).toInt();
    final idioma = c.miIdioma;
    final texto = m['texto']?.toString() ?? '';
    final t0 = (m['trad'] is Map) ? (m['trad'] as Map)[idioma] : null;
    final String trad = t0 is String ? t0 : '';
    final traducido = !mio &&
        m['idioma'] != null &&
        m['idioma'] != idioma &&
        trad.isNotEmpty;
    final pendiente = !mio && (m['pend'] is List) && (m['pend'] as List).contains(idioma);
    // nombre del autor solo donde habla más de uno (taller: cada conversación es con un solo técnico)
    String? autor;
    if (!mio && tec && _info?['tipo'] != 'directo') {
      // garantía: el título es "VIN · Taller"; del taller va solo su nombre
      final delTaller = _info?['tipo'] == 'garantia'
          ? (_info?['taller']?.toString() ?? m['autor']?.toString())
          : (_info?['titulo']?.toString() ?? m['autor']?.toString());
      autor = de == 'taller' ? delTaller : m['autor']?.toString();
    }
    final hora = DateTime.fromMillisecondsSinceEpoch((m['t'] as num).toInt());
    final verOriginal = _originales.contains(n);
    return Align(
      alignment: mio ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 520),
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.fromLTRB(11, 7, 11, 6),
        decoration: BoxDecoration(
          color: mio ? _kAzul.withOpacity(0.20) : Colors.grey.withOpacity(0.13),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (autor != null)
              Text(autor, style: const TextStyle(fontSize: 12, color: _kAzul))
                  .marginOnly(bottom: 2),
            if (m['archivo'] is Map) _adjunto(Map<String, dynamic>.from(m['archivo'])),
            if (texto.isNotEmpty) SelectableText(traducido ? trad : texto),
            if (traducido && verOriginal)
              Text('${nt('traducido')}: $texto',
                      style: const TextStyle(fontSize: 12, color: _kGris))
                  .marginOnly(top: 4),
            Row(mainAxisSize: MainAxisSize.min, children: [
              if (pendiente)
                Text(nt('traduciendo'),
                        style: const TextStyle(
                            fontSize: 11, color: _kGris, fontStyle: FontStyle.italic))
                    .marginOnly(right: 8),
              if (traducido)
                InkWell(
                  onTap: () => setState(() =>
                      verOriginal ? _originales.remove(n) : _originales.add(n)),
                  child: Text(nt('verOriginal'),
                      style: const TextStyle(
                          fontSize: 11,
                          color: _kGris,
                          decoration: TextDecoration.underline)),
                ).marginOnly(right: 8),
              Text(
                  '${_dos(hora.hour)}:${_dos(hora.minute)}${mio && tec && n <= leidoOtros ? '  ✓✓' : ''}',
                  style: const TextStyle(fontSize: 11, color: _kGris)),
            ]).marginOnly(top: 3),
          ],
        ),
      ),
    );
  }

  Widget _adjunto(Map<String, dynamic> a) {
    final tipo = a['tipo']?.toString() ?? '';
    final nombre = a['nombre']?.toString() ?? '';
    void abrir() => c.abrirArchivo(sala, a);
    // botón «Descargar» (Guardar como); sobre una foto va en un círculo oscuro, arriba a la derecha
    Widget bajar({bool sobreFoto = false}) => Tooltip(
          message: nt('descargar'),
          child: InkWell(
            onTap: () => c.guardarArchivo(sala, a),
            customBorder: const CircleBorder(),
            child: Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: sobreFoto
                  ? BoxDecoration(
                      color: Colors.black.withOpacity(0.55),
                      shape: BoxShape.circle)
                  : null,
              child: Icon(Icons.download_rounded,
                  size: 19, color: sobreFoto ? Colors.white : _kAzul),
            ),
          ),
        );
    Widget ficha(IconData icono) => Container(
          margin: const EdgeInsets.only(bottom: 4),
          decoration: BoxDecoration(
            border: Border.all(color: Colors.grey.withOpacity(0.35)),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(
              child: InkWell(
                onTap: abrir,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(icono, size: 20, color: _kAzul),
                    const SizedBox(width: 8),
                    Flexible(
                        child: Text(nombre, overflow: TextOverflow.ellipsis)),
                    const SizedBox(width: 8),
                    Text(_tam(a['tam']),
                        style: const TextStyle(fontSize: 11, color: _kGris)),
                  ]),
                ),
              ),
            ),
            bajar().marginOnly(right: 4),
          ]),
        );
    if (RegExp(r'^image/(jpeg|png|gif|webp|bmp)$').hasMatch(tipo)) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Stack(children: [
          InkWell(
            onTap: abrir,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: ConstrainedBox(
                constraints:
                    const BoxConstraints(maxWidth: 300, maxHeight: 260),
                child: Image.network(
                  c.urlArchivo(sala, a['id'].toString()),
                  headers: c.cabeceras(),
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => ficha(Icons.image_outlined),
                ),
              ),
            ),
          ),
          Positioned(top: 6, right: 6, child: bajar(sobreFoto: true)),
        ]),
      );
    }
    if (tipo.startsWith('video/')) return ficha(Icons.movie_outlined);
    if (tipo == 'application/pdf') return ficha(Icons.picture_as_pdf_outlined);
    if (tipo.startsWith('audio/')) return ficha(Icons.audiotrack_outlined);
    return ficha(Icons.insert_drive_file_outlined);
  }

  Widget _redactar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 12, 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        IconButton(
          tooltip: nt('adjuntar'),
          icon: const Icon(Icons.attach_file),
          onPressed: _adjuntar,
        ),
        Expanded(
          child: Focus(
            onKeyEvent: (node, e) {
              // Ctrl+V: también imágenes (ver _pegar)
              if (e is KeyDownEvent &&
                  e.logicalKey == LogicalKeyboardKey.keyV &&
                  HardwareKeyboard.instance.isControlPressed &&
                  !HardwareKeyboard.instance.isAltPressed) {
                _pegar();
                return KeyEventResult.handled;
              }
              if (e is KeyDownEvent &&
                  (e.logicalKey == LogicalKeyboardKey.enter ||
                      e.logicalKey == LogicalKeyboardKey.numpadEnter) &&
                  !HardwareKeyboard.instance.isShiftPressed) {
                _enviar();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: TextField(
              controller: _texto,
              focusNode: _foco,
              minLines: 1,
              maxLines: 5,
              maxLength: 2000,
              // botón derecho → Pegar: también imágenes (Flutter no muestra «Pegar» si en el portapapeles no hay
              // texto)
              contextMenuBuilder: (context, s) {
                final items = s.contextMenuButtonItems
                    .where((b) => b.type != ContextMenuButtonType.paste)
                    .toList();
                final i = items
                    .indexWhere((b) => b.type == ContextMenuButtonType.selectAll);
                items.insert(
                    i < 0 ? items.length : i,
                    ContextMenuButtonItem(
                        type: ContextMenuButtonType.paste,
                        onPressed: () {
                          ContextMenuController.removeAny();
                          _pegar();
                        }));
                return AdaptiveTextSelectionToolbar.buttonItems(
                    anchors: s.contextMenuAnchors, buttonItems: items);
              },
              decoration: InputDecoration(
                hintText: c.esTecnico ? nt('t_escribir') : nt('escribir'),
                counterText: '',
                isDense: true,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(18)),
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: nt('enviar'),
          icon: const Icon(Icons.send, color: _kAzul),
          onPressed: _enviar,
        ),
      ]),
    );
  }
}
