// NERVA DESK: soporte remoto para los talleres Nerva, contra la central propia (desk.devwdg.com).
// - Taller: ve si el técnico está disponible y pide asistencia con un botón.
// - Técnico (con su clave cargada): estado Disponible/Ocupado, pedidos y agenda de talleres.
// - Chat: cada lado traduce lo que RECIBE al idioma de su Windows (es/it/fr/en), vía la central.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:get/get.dart';

import '../common.dart' show showToast;
import '../consts.dart';
import '../models/platform_model.dart';
// Cliente HTTP de RustDesk: respeta el proxy configurado en el programa (talleres con proxy).
import '../utils/http_service.dart' as http;

const String kNervaCentral = 'https://desk.devwdg.com';
// Identifica al programa ante la central. No es secreta (va dentro del ejecutable): todo lo que
// cuesta plata o molesta (avisos, traducción) está limitado del lado de la central.
const String kNervaClaveApp = 'ytQ7VeWBO7NMvCiTlqs8-fKmSCTLplHE9EV9SmThcVY';
const String kNervaOptTecnico = 'nerva-tecnico';
const String kNervaOptEstado = 'nerva-tecnico-estado';
const String kNervaOriginal = 'nerva-original';
const String kNervaCodigoFuente = 'https://github.com/wgonzalez87/nervadesk';
const String kNervaLicencia = '$kNervaCentral/licencia';

const List<String> kNervaIdiomas = ['es', 'it', 'fr', 'en'];
const Map<String, String> kNervaNombreIdioma = {
  'es': 'Español',
  'it': 'Italiano',
  'fr': 'Français',
  'en': 'English',
};

/// Idioma de esta PC: el elegido en el programa o, si no, el de Windows. Fuera de es/it/fr/en, inglés.
String nervaIdioma() {
  var l = '';
  try {
    l = bind.mainGetLocalOption(key: kCommConfKeyLang);
  } catch (_) {}
  if (l.isEmpty || l == 'default') l = Platform.localeName;
  l = l.toLowerCase();
  if (l.length > 2) l = l.substring(0, 2);
  return kNervaIdiomas.contains(l) ? l : 'en';
}

const Map<String, Map<String, String>> _textos = {
  'codigo_fuente': {
    'es': 'Licencia y código fuente',
    'it': 'Licenza e codice sorgente',
    'fr': 'Licence et code source',
    'en': 'License and source code'
  },
  'titulo': {
    'es': 'Soporte Nerva',
    'it': 'Assistenza Nerva',
    'fr': 'Support Nerva',
    'en': 'Nerva Support'
  },
  'disponible': {
    'es': 'Técnico disponible',
    'it': 'Tecnico disponibile',
    'fr': 'Technicien disponible',
    'en': 'Technician available'
  },
  'ocupado': {
    'es': 'Técnico ocupado',
    'it': 'Tecnico occupato',
    'fr': 'Technicien occupé',
    'en': 'Technician busy'
  },
  'fuera': {
    'es': 'Soporte fuera de línea',
    'it': 'Assistenza non in linea',
    'fr': 'Support hors ligne',
    'en': 'Support offline'
  },
  'sincentral': {
    'es': 'Sin conexión con el soporte',
    'it': 'Nessuna connessione all\'assistenza',
    'fr': 'Pas de connexion au support',
    'en': 'No connection to support'
  },
  'cargando': {
    'es': 'Consultando…',
    'it': 'Verifica in corso…',
    'fr': 'Vérification…',
    'en': 'Checking…'
  },
  'solicitar': {
    'es': 'Solicitar asistencia',
    'it': 'Richiedi assistenza',
    'fr': 'Demander de l\'assistance',
    'en': 'Request assistance'
  },
  'confirmarPedido': {
    'es': '¿Desea solicitar asistencia al técnico?',
    'it': 'Vuole richiedere l\'assistenza del tecnico?',
    'fr': 'Voulez-vous demander l\'assistance du technicien ?',
    'en': 'Do you want to request assistance from the technician?'
  },
  'confirmar': {
    'es': 'Confirmar',
    'it': 'Conferma',
    'fr': 'Confirmer',
    'en': 'Confirm'
  },
  'cancelar': {
    'es': 'Cancelar',
    'it': 'Annulla',
    'fr': 'Annuler',
    'en': 'Cancel'
  },
  'enviado': {
    'es': 'Pedido enviado. El técnico recibió el aviso.',
    'it': 'Richiesta inviata. Il tecnico ha ricevuto l\'avviso.',
    'fr': 'Demande envoyée. Le technicien a été prévenu.',
    'en': 'Request sent. The technician has been notified.'
  },
  'visto': {
    'es': 'El técnico vio su pedido.',
    'it': 'Il tecnico ha visto la richiesta.',
    'fr': 'Le technicien a vu votre demande.',
    'en': 'The technician has seen your request.'
  },
  'conectando': {
    'es': 'El técnico se está conectando. Acepte la conexión.',
    'it': 'Il tecnico si sta collegando. Accetti la connessione.',
    'fr': 'Le technicien se connecte. Acceptez la connexion.',
    'en': 'The technician is connecting. Please accept the connection.'
  },
  'atendido': {
    'es': 'Asistencia finalizada.',
    'it': 'Assistenza conclusa.',
    'fr': 'Assistance terminée.',
    'en': 'Assistance completed.'
  },
  'errorEnvio': {
    'es': 'No se pudo enviar el pedido. Pruebe de nuevo.',
    'it': 'Impossibile inviare la richiesta. Riprovi.',
    'fr': 'Impossible d\'envoyer la demande. Réessayez.',
    'en': 'The request could not be sent. Please try again.'
  },
  'limite': {
    'es': 'Ya envió varios pedidos. Espere la respuesta del técnico.',
    'it': 'Ha già inviato diverse richieste. Attenda la risposta del tecnico.',
    'fr':
        'Vous avez déjà envoyé plusieurs demandes. Attendez la réponse du technicien.',
    'en':
        'You have already sent several requests. Please wait for the technician.'
  },
  'traducido': {
    'es': 'Original',
    'it': 'Originale',
    'fr': 'Original',
    'en': 'Original'
  },
};

/// Texto de la interfaz del taller en el idioma de esta PC.
String nt(String clave) {
  final t = _textos[clave];
  if (t == null) return clave;
  return t[nervaIdioma()] ?? t['en'] ?? clave;
}

class NervaDesk {
  NervaDesk._();
  static final NervaDesk i = NervaDesk._();

  // Estado del soporte: cargando | disponible | ocupado | fuera | sincentral | clavemala
  final estado = 'cargando'.obs;
  // Pedido del taller: '' | enviado | visto | conectando | atendido
  final pedidoEstado = ''.obs;
  final pedidoError = ''.obs;
  final enviando = false.obs;

  // Técnico
  final esTecnico = false.obs;
  final miEstado = 'disponible'.obs;
  final pedidos = <Map<String, dynamic>>[].obs;
  final agenda = <String, Map<String, dynamic>>{}.obs;
  final vistos = <String, int>{}.obs;
  final pendientes = 0.obs;

  int? _pedidoN;
  String _miId = '';
  bool _iniciado = false;
  bool _primeraCarga = true;
  Timer? _timerEstado;
  Timer? _timerPedido;
  final Set<int> _avisados = {};
  final Map<String, String> _idiomaPeer = {};

  String get claveTecnico {
    try {
      return bind.mainGetLocalOption(key: kNervaOptTecnico);
    } catch (_) {
      return '';
    }
  }

  // El cliente de RustDesk, cuando va por proxy, identifica cada pedido por su URL: dos pedidos
  // simultáneos a la misma URL se pisarían. Por eso van en fila por URL. Los plazos los pone él.
  final Map<String, Future<void>> _filas = {};

  Future<http.Response> _req(String metodo, String ruta,
      {Map<String, dynamic>? cuerpo, bool tecnico = false, String? clave}) {
    final h = <String, String>{
      'Content-Type': 'application/json; charset=utf-8',
      'User-Agent': 'NervaDesk',
    };
    if (tecnico) {
      h['X-ND-Tecnico'] = clave ?? claveTecnico;
    } else {
      h['X-ND-Clave'] = kNervaClaveApp;
    }
    final uri = Uri.parse('$kNervaCentral$ruta');
    final listo = Completer<http.Response>();
    final anterior = _filas[uri.toString()] ?? Future<void>.value();
    final esta = anterior.then((_) async {
      try {
        listo.complete(metodo == 'GET'
            ? await http.get(uri, headers: h)
            : await http.post(uri, headers: h, body: jsonEncode(cuerpo ?? {})));
      } catch (e, st) {
        listo.completeError(e, st);
      }
    });
    _filas[uri.toString()] = esta;
    esta.whenComplete(() {
      if (identical(_filas[uri.toString()], esta))
        _filas.remove(uri.toString());
    });
    return listo.future;
  }

  Map<String, dynamic> _json(http.Response r) {
    // r.body: el cliente de RustDesk arma la respuesta desde un String (bodyBytes podría ser latin1)
    final j = jsonDecode(r.body);
    return j is Map<String, dynamic> ? j : <String, dynamic>{};
  }

  Future<String> _id() async {
    if (_miId.isEmpty) {
      try {
        _miId = (await bind.mainGetMyId()).replaceAll(' ', '');
      } catch (_) {}
    }
    return _miId;
  }

  /// Arranca la consulta periódica (ventana principal).
  void iniciar() {
    if (_iniciado) return;
    _iniciado = true;
    esTecnico.value = claveTecnico.isNotEmpty;
    try {
      if (bind.mainGetLocalOption(key: kNervaOptEstado) == 'ocupado') {
        miEstado.value = 'ocupado';
      }
    } catch (_) {}
    _ciclo();
    _timerEstado = Timer.periodic(const Duration(seconds: 30), (_) => _ciclo());
  }

  void detener() {
    _timerEstado?.cancel();
    _timerPedido?.cancel();
    _iniciado = false;
  }

  Future<void> _ciclo() async {
    if (esTecnico.value) {
      await _latido();
    } else {
      await _consultarEstado();
    }
  }

  // ---------------- Taller ----------------

  Future<void> _consultarEstado() async {
    try {
      final id = await _id();
      final r =
          await _req('GET', '/api/estado?id=${Uri.encodeQueryComponent(id)}');
      estado.value = r.statusCode == 200
          ? (_json(r)['estado']?.toString() ?? 'fuera')
          : 'sincentral';
    } catch (_) {
      estado.value = 'sincentral';
    }
  }

  Future<void> pedir() async {
    if (enviando.value) return;
    enviando.value = true;
    pedidoError.value = '';
    try {
      final id = await _id();
      final r = await _req('POST', '/api/pedido',
          cuerpo: {'id': id, 'idioma': nervaIdioma()});
      if (r.statusCode == 200) {
        final j = _json(r);
        _pedidoN = (j['n'] as num?)?.toInt();
        pedidoEstado.value = j['estado']?.toString() ?? 'enviado';
        _seguirPedido();
      } else if (r.statusCode == 409) {
        estado.value = 'fuera';
        pedidoError.value = nt('fuera');
      } else if (r.statusCode == 429) {
        pedidoError.value = nt('limite');
      } else {
        pedidoError.value = nt('errorEnvio');
      }
    } catch (_) {
      pedidoError.value = nt('errorEnvio');
    } finally {
      enviando.value = false;
    }
  }

  void _seguirPedido() {
    _timerPedido?.cancel();
    final desde = DateTime.now();
    _timerPedido = Timer.periodic(const Duration(seconds: 10), (t) async {
      if (_pedidoN == null || DateTime.now().difference(desde).inMinutes > 90) {
        t.cancel();
        return;
      }
      try {
        final id = await _id();
        final r = await _req(
            'GET', '/api/pedido/$_pedidoN?id=${Uri.encodeQueryComponent(id)}');
        if (r.statusCode != 200) return;
        final e = _json(r)['estado']?.toString() ?? '';
        pedidoEstado.value = e;
        if (e == 'atendido') {
          t.cancel();
          Timer(const Duration(minutes: 2), () {
            if (pedidoEstado.value == 'atendido') pedidoEstado.value = '';
          });
        }
      } catch (_) {}
    });
  }

  // ---------------- Técnico ----------------

  Future<void> _latido() async {
    try {
      final r = await _req('POST', '/api/tecnico/estado',
          cuerpo: {'estado': miEstado.value}, tecnico: true);
      if (r.statusCode == 401) {
        estado.value = 'clavemala';
        return;
      }
      if (r.statusCode != 200) {
        estado.value = 'sincentral';
        return;
      }
      estado.value = _json(r)['estado']?.toString() ?? 'fuera';
      await cargarPedidos();
    } catch (_) {
      estado.value = 'sincentral';
    }
  }

  Future<void> cargarPedidos() async {
    try {
      final r = await _req('GET', '/api/tecnico/pedidos', tecnico: true);
      if (r.statusCode != 200) return;
      final lista = ((_json(r)['pedidos'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      pedidos.assignAll(lista);
      final abiertos = lista
          .where((p) => p['estado'] == 'enviado' || p['estado'] == 'visto')
          .toList();
      pendientes.value = abiertos.length;
      for (final p in abiertos) {
        final n = (p['n'] as num?)?.toInt() ?? 0;
        if (_avisados.add(n) && !_primeraCarga && p['estado'] == 'enviado') {
          showToast('${p['taller']}: ${nt('solicitar').toLowerCase()}',
              timeout: const Duration(seconds: 8));
        }
      }
      _primeraCarga = false;
    } catch (_) {}
  }

  Future<bool> marcar(int n, String nuevo) async {
    try {
      final r = await _req('POST', '/api/tecnico/pedido/$n',
          cuerpo: {'estado': nuevo}, tecnico: true);
      if (r.statusCode == 200) {
        await cargarPedidos();
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// Al abrir la lista de pedidos: los nuevos pasan a "visto" (el taller lo ve en su pantalla).
  Future<void> marcarVistos() async {
    final nuevos = pedidos.where((p) => p['estado'] == 'enviado').toList();
    for (final p in nuevos) {
      final n = (p['n'] as num?)?.toInt();
      if (n != null) await marcar(n, 'visto');
    }
  }

  Future<void> cargarAgenda() async {
    try {
      final r = await _req('GET', '/api/tecnico/agenda', tecnico: true);
      if (r.statusCode != 200) return;
      final j = _json(r);
      final a = (j['agenda'] as Map?) ?? {};
      agenda.assignAll(a.map((k, v) =>
          MapEntry(k.toString(), Map<String, dynamic>.from(v as Map))));
      final v = (j['vistos'] as Map?) ?? {};
      vistos.assignAll(
          v.map((k, t) => MapEntry(k.toString(), (t as num).toInt())));
    } catch (_) {}
  }

  /// Agenda (o borra, con nombre vacío) un taller por su ID.
  Future<bool> agendar(
      String id, String nombre, String pais, String? idioma) async {
    try {
      final r = await _req('POST', '/api/tecnico/agenda',
          cuerpo: {
            'id': id.replaceAll(' ', ''),
            'nombre': nombre,
            'pais': pais,
            'idioma': idioma
          },
          tecnico: true);
      if (r.statusCode == 200) {
        await cargarAgenda();
        await cargarPedidos();
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// Verifica la clave contra la central y, si anda, la guarda. Devuelve el error o null.
  Future<String?> activarTecnico(String clave) async {
    clave = clave.trim();
    if (clave.isEmpty) return 'Falta la clave';
    try {
      final r = await _req('GET', '/api/tecnico/pedidos',
          tecnico: true, clave: clave);
      if (r.statusCode == 401) return 'Clave incorrecta';
      if (r.statusCode != 200) return 'La central respondió ${r.statusCode}';
    } catch (_) {
      return nt('sincentral');
    }
    await bind.mainSetLocalOption(key: kNervaOptTecnico, value: clave);
    esTecnico.value = true;
    _primeraCarga = true;
    await _ciclo();
    return null;
  }

  Future<void> salirTecnico() async {
    try {
      await _req('POST', '/api/tecnico/estado',
          cuerpo: {'estado': 'fuera'}, tecnico: true);
    } catch (_) {}
    await bind.mainSetLocalOption(key: kNervaOptTecnico, value: '');
    esTecnico.value = false;
    pedidos.clear();
    agenda.clear();
    pendientes.value = 0;
    await _ciclo();
  }

  Future<void> cambiarEstado(String nuevo) async {
    miEstado.value = nuevo;
    await bind.mainSetLocalOption(key: kNervaOptEstado, value: nuevo);
    await _latido();
  }

  /// El técnico se conecta a un taller: la central habilita la traducción y marca el pedido.
  Future<void> avisarSesion(String peerId) async {
    if (claveTecnico.isEmpty) return;
    final id = peerId.replaceAll(' ', '');
    try {
      final r = await _req('POST', '/api/tecnico/sesion',
          cuerpo: {'id': id}, tecnico: true);
      if (r.statusCode == 200) {
        final t = _json(r)['taller'];
        if (t is Map && t['idioma'] != null) {
          _idiomaPeer[id] = t['idioma'].toString();
        }
      }
    } catch (_) {}
  }

  // ---------------- Traducción del chat ----------------

  static const Map<String, List<String>> _palabras = {
    'es': [
      'el',
      'los',
      'las',
      'que',
      'por',
      'para',
      'con',
      'está',
      'esta',
      'pero',
      'como',
      'ya',
      'muy',
      'hola',
      'gracias',
      'sí',
      'tengo',
      'puede',
      'cuando',
      'también',
      'hay',
      'qué',
      'cómo',
      'del',
      'se',
      'lo',
      'mi',
      'yo',
      'no'
    ],
    'it': [
      'il',
      'gli',
      'che',
      'per',
      'è',
      'ma',
      'come',
      'già',
      'molto',
      'ciao',
      'grazie',
      'non',
      'ho',
      'può',
      'della',
      'sono',
      'anche',
      'quando',
      'cosa',
      'perché',
      'di',
      'mi',
      'io',
      'questo',
      'ok'
    ],
    'fr': [
      'le',
      'les',
      'que',
      'pour',
      'avec',
      'est',
      'mais',
      'comme',
      'déjà',
      'très',
      'bonjour',
      'merci',
      'ne',
      'pas',
      'oui',
      'je',
      'vous',
      'aussi',
      'quand',
      'des',
      'du',
      'et',
      'ce',
      'il',
      'une'
    ],
    'en': [
      'the',
      'and',
      'is',
      'are',
      'for',
      'with',
      'but',
      'already',
      'very',
      'hello',
      'thanks',
      'not',
      'yes',
      'have',
      'can',
      'this',
      'that',
      'you',
      'also',
      'when',
      'what',
      'it',
      'to',
      'of',
      'please'
    ],
  };

  /// Idioma probable de un texto corto, solo si es bastante claro (para no gastar en traducir
  /// algo que ya está en el idioma de esta PC). Devuelve null si no está seguro.
  static String? idiomaProbable(String texto) {
    final palabras = texto
        .toLowerCase()
        .split(RegExp(r"[^a-záéíóúüñàèìòùâêîôûçëïœ]+"))
        .where((w) => w.isNotEmpty)
        .toList();
    final puntos = <String, int>{};
    for (final l in _palabras.keys) {
      puntos[l] = palabras.where((w) => _palabras[l]!.contains(w)).length;
    }
    final orden = puntos.entries.toList()..sort((a, b) => b.value - a.value);
    if (orden[0].value >= 2 && orden[0].value >= orden[1].value + 2) {
      return orden[0].key;
    }
    return null;
  }

  /// Traduce un mensaje recibido al idioma de esta PC. Devuelve null si no hace falta o si falla
  /// (en ese caso queda el original). soyControlador: esta PC es la del técnico.
  Future<String?> traducirRecibido(String texto,
      {required bool soyControlador, required String peerId}) async {
    final a = nervaIdioma();
    final t = texto.trim();
    if (t.isEmpty || t.length > 1000) return null;
    if (idiomaProbable(t) == a) return null;
    try {
      http.Response r;
      if (soyControlador) {
        if (claveTecnico.isEmpty) return null;
        final de = _idiomaPeer[peerId.replaceAll(' ', '')];
        if (de == a) return null;
        r = await _req('POST', '/api/tecnico/traducir',
            cuerpo: {'texto': t, 'a': a, if (de != null) 'de': de},
            tecnico: true);
      } else {
        r = await _req('POST', '/api/traducir',
            cuerpo: {'id': await _id(), 'texto': t, 'a': a});
      }
      if (r.statusCode != 200) return null;
      final s = _json(r)['texto']?.toString().trim() ?? '';
      if (s.isEmpty || s.toLowerCase() == t.toLowerCase()) return null;
      return s;
    } catch (_) {
      return null;
    }
  }
}
