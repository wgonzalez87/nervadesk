// NERVA DESK: llamada entre técnicos. La llamada en sí (voz, cámara y pantalla compartida) se hace en el navegador, en
// la app del equipo (desk.devwdg.com/equipo/, WebRTC; ver llamada.js de la central). NervaDesk avisa cuando entra una
// (suena, aviso de Windows, ventana al frente, Atender / Rechazar) y abre el navegador ya adentro (código de un solo
// uso, sin escribir la clave) para llamar o para atender.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../common.dart' show globalKey, showToast;
import 'nerva_desk.dart';

class NervaLlamadas {
  NervaLlamadas._();
  static final i = NervaLlamadas._();

  Timer? _timer;
  final Set<String> _vistas = {};
  String? _sonando;
  BuildContext? _dialogo;
  Timer? _timbre;
  bool _revisando = false;

  /// Revisa cada 3 s si alguien me está llamando (solo con la clave de técnico).
  void iniciar() {
    _timer ??= Timer.periodic(const Duration(seconds: 3), (_) => _revisar());
  }

  /// Abre la app del equipo en el navegador con lo que tiene que hacer (#llamar=<usuario> o #llamada=<id>&atender=1).
  Future<bool> _abrir(String accion) async {
    try {
      final n = NervaDesk.i;
      final r = await n.central('POST', '/api/tecnico/chat/movil/codigo', tecnico: true);
      final c = r.statusCode == 200 ? (n.json(r)['codigo']?.toString() ?? '') : '';
      final url = '$kNervaCentral/equipo/#${c.isEmpty ? '' : 'c=$c&'}$accion';
      return await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  /// 📞 de la conversación privada o de la lista Equipo.
  Future<void> llamar(String usuario) async {
    showToast(nt('t_abriendoLlamada'), timeout: const Duration(seconds: 6));
    if (!await _abrir('llamar=${Uri.encodeComponent(usuario)}')) {
      showToast(nt('t_sinNavegador'));
    }
  }

  Future<void> _revisar() async {
    final n = NervaDesk.i;
    if (_revisando || !n.esTecnico.value || n.claveTecnico.isEmpty) return;
    _revisando = true;
    try {
      final r = await n.central('GET', '/api/tecnico/llamada', tecnico: true);
      if (r.statusCode != 200) return;
      final ent = ((n.json(r)['entrantes'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      // la cortaron, la atendió en otro lado (celular, navegador) o dejó de sonar
      if (_sonando != null && !ent.any((e) => e['id'] == _sonando)) _cerrar();
      for (final e in ent) {
        final id = e['id']?.toString() ?? '';
        if (id.isEmpty || !_vistas.add(id)) continue;
        if (_sonando == null) _mostrar(id, e['deNombre']?.toString() ?? '');
      }
    } catch (_) {
    } finally {
      _revisando = false;
    }
  }

  void _mostrar(String id, String quien) {
    final ctx = globalKey.currentContext;
    if (ctx == null) return;
    _sonando = id;
    unawaited(NervaDesk.i.alFrente());
    unawaited(nervaAvisoWindows('📞 $quien', nt('t_teLlama')));
    nervaSonido();
    _timbre?.cancel();
    _timbre = Timer.periodic(const Duration(milliseconds: 2500), (_) => nervaSonido());
    showDialog<void>(
      context: ctx,
      barrierDismissible: false,
      builder: (d) {
        _dialogo = d;
        return AlertDialog(
          title: Row(children: [
            const Icon(Icons.call, color: Color(0xFF2EA043)),
            const SizedBox(width: 10),
            Expanded(child: Text(quien, overflow: TextOverflow.ellipsis)),
          ]),
          content: Text(nt('t_teLlama')),
          actions: [
            TextButton(
              onPressed: () {
                _cerrar();
                unawaited(NervaDesk.i
                    .central('POST', '/api/tecnico/llamada/$id/rechazar', tecnico: true)
                    .then((_) {}, onError: (_) {}));
              },
              child: Text(nt('t_rechazar'), style: const TextStyle(color: Colors.redAccent)),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2EA043), foregroundColor: Colors.white),
              onPressed: () async {
                _cerrar();
                if (!await _abrir('llamada=$id&atender=1')) showToast(nt('t_sinNavegador'));
              },
              icon: const Icon(Icons.call, size: 18),
              label: Text(nt('t_atender')),
            ),
          ],
        );
      },
    ).whenComplete(() {
      _timbre?.cancel();
      _dialogo = null;
      _sonando = null;
    });
  }

  void _cerrar() {
    _timbre?.cancel();
    final d = _dialogo;
    _dialogo = null;
    _sonando = null;
    if (d != null && d.mounted) Navigator.of(d).pop();
  }
}
