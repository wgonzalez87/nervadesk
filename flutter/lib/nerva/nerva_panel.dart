// NERVA DESK: tarjeta "Soporte Nerva" del panel izquierdo y sus diálogos.
// Taller: cada técnico con su estado, su globito de chat y su "Solicitar asistencia" (atienden por separado).
// Técnico: Disponible/Ocupado, pedidos, chat (pestaña) y agenda. Todo en el idioma de la PC (es/it/fr/en).
// Los dos: aviso de versión nueva con el botón Actualizar (nerva_update.dart) y el número de versión en el menú ⋮.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../common.dart';
import '../common/widgets/peers_view.dart' show peerSearchText;
import 'nerva_chat.dart';
import 'nerva_desk.dart';
import 'nerva_update.dart';

const Color _kVerde = Color(0xFF3FB950);
const Color _kAmbar = Color(0xFFD29922);
const Color _kGris = Color(0xFF8B949E);
const Color _kRojo = Color(0xFFE5534B);
const Color _kAzul = Color(0xFF008ACE);

/// Subtítulo de un equipo con la versión de NervaDesk que tiene (en ámbar si no es la publicada).
Widget _detalleConVersion(String detalle, int? version, int estable) {
  if (version == null || version <= 0) return Text(detalle);
  final vieja = estable > 0 && version < estable;
  return Text.rich(TextSpan(children: [
    TextSpan(text: '$detalle · '),
    TextSpan(
        text: nt('e_version').replaceAll('{v}', '$version') +
            (vieja ? ' (${nt('e_desactualizada')})' : ''),
        style: vieja
            ? const TextStyle(color: _kAmbar, fontWeight: FontWeight.w600)
            : null),
  ]));
}

Color _colorEstado(String e) {
  if (e == 'disponible') return _kVerde;
  if (e == 'ocupado') return _kAmbar;
  if (e == 'clavemala') return _kRojo;
  return _kGris;
}

String _haceCuanto(dynamic ms) => nervaHaceCuanto(ms);

String _idBonito(String id) =>
    id.replaceAllMapped(RegExp(r'(\d{3})(?=\d)'), (m) => '${m[1]} ');

const Map<String, String> _kEstadoPedido = {
  'enviado': 't_pNuevo',
  'visto': 't_pVisto',
  'conectando': 't_pConectando',
  'atendido': 't_pAtendido',
};

class NervaPanel extends StatefulWidget {
  const NervaPanel({Key? key}) : super(key: key);

  @override
  State<NervaPanel> createState() => _NervaPanelState();
}

class _NervaPanelState extends State<NervaPanel> {
  final NervaDesk n = NervaDesk.i;
  final NervaChat c = NervaChat.i;
  final NervaUpdate u = NervaUpdate.i;

  @override
  void initState() {
    super.initState();
    n.iniciar();
    c.iniciar();
    u.iniciar();
  }

  @override
  Widget build(BuildContext context) {
    final tenue =
        Theme.of(context).textTheme.titleLarge?.color?.withOpacity(0.5);
    return Container(
      margin: const EdgeInsets.only(left: 20, right: 11, top: 14, bottom: 6),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 2, color: MyTheme.accent),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 7),
                child: Obx(() => n.esTecnico.value
                    ? _tecnico(context, tenue)
                    : _taller(context, tenue)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _encabezado(
      String titulo, Color? tenue, List<PopupMenuEntry<String>> items) {
    return SizedBox(
      height: 25,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Text(titulo,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, color: tenue)),
          ),
          PopupMenuButton<String>(
            padding: EdgeInsets.zero,
            iconSize: 16,
            tooltip: '',
            icon: Icon(Icons.more_vert, size: 16, color: tenue),
            itemBuilder: (_) => [
              ...items,
              const PopupMenuDivider(),
              PopupMenuItem<String>(
                  enabled: false,
                  value: 'version',
                  child: Text(
                      'NervaDesk · ${nt('u_version').replaceAll('{n}', '$kNervaVersion')}',
                      style: const TextStyle(fontSize: 12))),
            ],
            onSelected: _menu,
          ),
        ],
      ),
    );
  }

  /// Aviso de versión nueva con el botón Actualizar (y el avance de la descarga e instalación).
  Widget _avisoActualizacion(Color? tenue) {
    return Obx(() {
      if (u.nueva.value == null) return const SizedBox.shrink();
      final e = u.estado.value;
      final notas = u.notas();
      final p = u.progreso.value;
      return Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 2, bottom: 8),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          border: Border.all(color: _kAzul.withOpacity(0.6)),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              const Icon(Icons.system_update_alt, size: 16, color: _kAzul),
              const SizedBox(width: 6),
              Expanded(
                child: Text(nt('u_hay'),
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600)),
              ),
            ]),
            if (notas.isNotEmpty)
              Text(notas, style: TextStyle(fontSize: 12, color: tenue))
                  .marginOnly(top: 4),
            const SizedBox(height: 6),
            if (e == 'descargando') ...[
              LinearProgressIndicator(value: p > 0 ? p : null),
              Text(nt('u_descargando').replaceAll('{n}', '${(p * 100).round()}'),
                      style: TextStyle(fontSize: 12, color: tenue))
                  .marginOnly(top: 4),
            ] else if (e == 'instalando')
              Text(u.esPortable ? nt('u_reiniciando') : nt('u_instalando'),
                  style: const TextStyle(fontSize: 12))
            else if (e == 'reabrir')
              Text(nt('u_reabrir'),
                  style: const TextStyle(fontSize: 12, color: _kVerde))
            else ...[
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: u.actualizar,
                  child: Text(nt('u_actualizar')),
                ),
              ),
              if (e == 'error')
                Text(u.error.value,
                        style: const TextStyle(fontSize: 12, color: _kRojo))
                    .marginOnly(top: 6),
            ],
          ],
        ),
      );
    });
  }

  Widget _lineaEstado(String texto, Color color) {
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 7),
        Expanded(
          child: Text(texto,
              style: const TextStyle(fontSize: 13),
              overflow: TextOverflow.ellipsis),
        ),
      ],
    ).marginOnly(top: 4, bottom: 8);
  }

  /// Globito de chat con un técnico (con la cantidad de mensajes suyos sin leer).
  Widget _globo(String usuario, {required String tooltip}) {
    return Obx(() {
      final sl = c.sinLeerDe[usuario] ?? 0;
      return Tooltip(
        message: tooltip,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => abrirPestanaChat(sala: usuario),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Stack(clipBehavior: Clip.none, children: [
              Icon(sl > 0 ? Icons.chat_bubble : Icons.chat_bubble_outline,
                  size: 20, color: _kAzul),
              if (sl > 0)
                Positioned(
                  right: -6,
                  top: -5,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 15),
                    height: 15,
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                        color: _kRojo, borderRadius: BorderRadius.circular(8)),
                    child: Text('$sl',
                        style: const TextStyle(
                            color: Colors.white, fontSize: 10, height: 1.1)),
                  ),
                ),
            ]),
          ),
        ),
      );
    });
  }

  // ---------------- Taller ----------------

  Widget _taller(BuildContext context, Color? tenue) {
    final e = n.estado.value;
    final ts = n.tecnicosTaller.toList();
    if (n.autorizado.value == false) return _pendiente(tenue);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _encabezado(nt('titulo'), tenue, [
          PopupMenuItem(value: 'movil', child: Text(nt('m_movil'))),
          PopupMenuItem(value: 'tecnico', child: Text(nt('t_acceso'))),
        ]),
        _avisoActualizacion(tenue),
        // sin la lista (consultando o sin conexión): solo el estado general
        if (ts.isEmpty) _lineaEstado(nt(e), _colorEstado(e)),
        ...ts.map((t) => _filaTecnico(t, tenue)),
      ],
    );
  }

  /// Taller sin autorizar: solo su ID para pasárselo a Nerva (y el acceso técnico, y el aviso de versión nueva).
  Widget _pendiente(Color? tenue) {
    final id = n.miIdTexto.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _encabezado(nt('titulo'), tenue, [
          PopupMenuItem(value: 'tecnico', child: Text(nt('t_acceso'))),
        ]),
        _avisoActualizacion(tenue),
        Row(children: [
          const Icon(Icons.lock_clock_outlined, size: 16, color: _kAmbar),
          const SizedBox(width: 6),
          Expanded(
            child: Text(nt('p_titulo'),
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          ),
        ]).marginOnly(top: 4),
        Text(nt('p_texto'), style: TextStyle(fontSize: 12, color: tenue))
            .marginOnly(top: 6),
        if (id.isNotEmpty)
          SelectableText(_idBonito(id),
                  style: const TextStyle(
                      fontSize: 20, fontWeight: FontWeight.w600, letterSpacing: 1))
              .marginOnly(top: 6),
        Text(nt('p_auto'), style: TextStyle(fontSize: 12, color: tenue))
            .marginOnly(top: 6, bottom: 8),
      ],
    );
  }

  /// Un técnico: nombre · país, estado, globito de chat y su botón "Solicitar asistencia".
  Widget _filaTecnico(Map<String, dynamic> t, Color? tenue) {
    final u = t['usuario']?.toString() ?? '';
    final e = t['estado']?.toString() ?? 'fuera';
    final p = n.pedidoDe[u] ?? '';
    final error = n.errorDe[u] ?? '';
    final enCurso = p == 'enviado' || p == 'visto' || p == 'conectando';
    final enviando = n.enviandoA.value == u;
    final puede = (e == 'disponible' || e == 'ocupado') &&
        n.enviandoA.value.isEmpty &&
        !enCurso;
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [
            Container(
              width: 8,
              height: 8,
              decoration:
                  BoxDecoration(color: _colorEstado(e), shape: BoxShape.circle),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(nervaNombreTec(t),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w600)),
                  Text(nervaEstadoTec(e),
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: tenue)),
                ],
              ),
            ),
            _globo(u,
                tooltip: nt('chatCon')
                    .replaceAll('{n}', t['nombre']?.toString() ?? u)),
          ]),
          const SizedBox(height: 5),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: puede ? () => _dialogoPedido(t) : null,
              child: enviando
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(nt('solicitar'), textAlign: TextAlign.center),
            ),
          ),
          if (p.isNotEmpty)
            Text(nt(p),
                    style: TextStyle(
                        fontSize: 12,
                        color: p == 'conectando' ? _kVerde : tenue))
                .marginOnly(top: 6),
          if (error.isNotEmpty)
            Text(error, style: const TextStyle(fontSize: 12, color: _kRojo))
                .marginOnly(top: 6),
        ],
      ),
    );
  }

  void _dialogoPedido(Map<String, dynamic> t) {
    final u = t['usuario']?.toString() ?? '';
    gFFI.dialogManager.show((setState, close, context) {
      Future<void> confirmar() async {
        close();
        await n.pedir(u);
      }

      return CustomAlertDialog(
        title: Text(nt('solicitar')),
        content: Text(nt('confirmarPedidoA').replaceAll('{n}', nervaNombreTec(t))),
        actions: [
          dialogButton(nt('cancelar'), onPressed: close, isOutline: true),
          dialogButton(nt('confirmar'), onPressed: confirmar),
        ],
        onSubmit: confirmar,
        onCancel: close,
      );
    });
  }

  // ---------------- Técnico ----------------

  Widget _tecnico(BuildContext context, Color? tenue) {
    final e = n.estado.value;
    String texto;
    if (e == 'sincentral') {
      texto = nt('t_sinCentral');
    } else if (e == 'clavemala') {
      texto = nt('t_claveMala');
    } else if (e == 'cargando') {
      texto = nt('t_conectando');
    } else {
      texto =
          '${nt('t_teVen')}${e == 'fuera' ? nt('t_fuera') : e == 'ocupado' ? (n.conexiones.value > 0 && n.miEstado.value == 'disponible' ? nt('t_ocupadoConexion') : nt('t_ocupado').toLowerCase()) : nt('t_disponible').toLowerCase()}';
    }
    final mio = n.miEstado.value;
    Widget opcion(String valor, String etiqueta) {
      final activo = mio == valor;
      return Expanded(
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            backgroundColor:
                activo ? _colorEstado(valor).withOpacity(0.18) : null,
            side: BorderSide(
                color: activo
                    ? _colorEstado(valor)
                    : Colors.grey.withOpacity(0.4)),
          ),
          onPressed: activo ? null : () => n.cambiarEstado(valor),
          child: Text(etiqueta,
              style: TextStyle(
                  fontSize: 12, color: activo ? _colorEstado(valor) : null)),
        ),
      );
    }

    final pend = n.pendientes.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _encabezado(nt('t_titulo'), tenue, [
          PopupMenuItem(value: 'agenda', child: Text(nt('t_agenda'))),
          PopupMenuItem(value: 'web', child: Text(nt('t_chatCelular'))),
          PopupMenuItem(value: 'salir', child: Text(nt('t_salir'))),
        ]),
        _avisoActualizacion(tenue),
        _lineaEstado(texto, _colorEstado(e)),
        // los demás técnicos (cada uno atiende por separado): cómo los ven los talleres
        Obx(() => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: n.equipoTec.map((t) {
                final et = t['estado']?.toString() ?? 'fuera';
                return Row(children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration:
                        BoxDecoration(color: _colorEstado(et), shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('${nervaNombreTec(t)}: ${nervaEstadoTec(et).toLowerCase()}',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: tenue)),
                  ),
                ]).marginOnly(left: 1, bottom: 6);
              }).toList(),
            )),
        // equipos nuevos que esperan que un técnico los autorice
        Obx(() {
          final ep = n.equiposPendientes.value;
          if (ep <= 0) return const SizedBox.shrink();
          return InkWell(
            onTap: _dialogoAgenda,
            child: Row(children: [
              const Icon(Icons.lock_clock_outlined, size: 14, color: _kAmbar),
              const SizedBox(width: 6),
              Expanded(
                child: Text(nt('t_pendientesN').replaceAll('{n}', '$ep'),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: _kAmbar)),
              ),
              Text(nt('t_revisar'),
                  style: const TextStyle(fontSize: 12, color: _kAzul)),
            ]).marginOnly(bottom: 8),
          );
        }),
        Row(children: [
          opcion('disponible', nt('t_disponible')),
          const SizedBox(width: 6),
          opcion('ocupado', nt('t_ocupado')),
        ]),
        Row(children: [
          Expanded(
            child: ElevatedButton(
              style: pend > 0
                  ? ElevatedButton.styleFrom(backgroundColor: _kAmbar)
                  : null,
              onPressed: _dialogoPedidos,
              child: Text(pend > 0 ? '${nt('t_pedidos')}: $pend' : nt('t_pedidos'),
                  overflow: TextOverflow.ellipsis),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Obx(() {
              final sl = c.sinLeer.value;
              return OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  side: BorderSide(
                      color: sl > 0 ? _kAzul : Colors.grey.withOpacity(0.4)),
                ),
                onPressed: () => abrirPestanaChat(),
                icon: Icon(sl > 0 ? Icons.chat_bubble : Icons.chat_bubble_outline,
                    size: 15, color: _kAzul),
                label: Text(sl > 0 ? 'Chat · $sl' : 'Chat',
                    style: const TextStyle(fontSize: 12)),
              );
            }),
          ),
        ]).marginOnly(top: 6),
      ],
    );
  }

  void _menu(String opcion) {
    if (opcion == 'movil') dialogoCelular(tecnico: false);
    if (opcion == 'tecnico') _dialogoClave();
    if (opcion == 'agenda') _dialogoAgenda();
    // el celular del técnico entra a /equipo/ con un QR (sin escribir la clave)
    if (opcion == 'web') dialogoCelular(tecnico: true);
    if (opcion == 'salir') {
      n.salirTecnico().then((_) => c.reiniciar());
    }
  }

  void _dialogoClave() {
    final ctrl = TextEditingController();
    var error = '';
    var probando = false;
    gFFI.dialogManager.show((setState, close, context) {
      Future<void> probar() async {
        setState(() {
          probando = true;
          error = '';
        });
        final r = await n.activarTecnico(ctrl.text);
        if (r == null) {
          close();
          c.reiniciar();
        } else {
          setState(() {
            probando = false;
            error = r;
          });
        }
      }

      return CustomAlertDialog(
        title: Text(nt('t_acceso')),
        content: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 420),
          child: TextField(
            controller: ctrl,
            autofocus: true,
            obscureText: true,
            decoration: InputDecoration(
                labelText: nt('t_clave'),
                errorText: error.isEmpty ? null : error),
            onSubmitted: (_) => probar(),
          ),
        ),
        actions: [
          dialogButton(nt('cancelar'), onPressed: close, isOutline: true),
          dialogButton(nt('t_entrar'), onPressed: probando ? null : probar),
        ],
        onCancel: close,
      );
    });
  }

  void _dialogoPedidos() {
    n.cargarPedidos().then((_) => n.marcarVistos());
    n.cargarAgenda();
    gFFI.dialogManager.show((setState, close, context) {
      return CustomAlertDialog(
        title: Text(nt('t_pedidosTitulo')),
        contentBoxConstraints:
            const BoxConstraints(minWidth: 560, maxWidth: 560, maxHeight: 460),
        content: Obx(() {
          final lista = n.pedidos.toList();
          if (lista.isEmpty) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(nt('t_sinPedidos')),
            );
          }
          return SingleChildScrollView(
            child: Column(
              children: lista.map((p) => _filaPedido(p, close)).toList(),
            ),
          );
        }),
        actions: [
          dialogButton(nt('t_agendaBoton'),
              onPressed: _dialogoAgenda, isOutline: true),
          dialogButton(nt('t_cerrar'), onPressed: close),
        ],
        onCancel: close,
      );
    });
  }

  Widget _filaPedido(Map<String, dynamic> p, VoidCallback cerrar) {
    final id = p['id']?.toString() ?? '';
    final num_ = (p['n'] as num?)?.toInt() ?? 0;
    final est = p['estado']?.toString() ?? '';
    final taller = p['taller']?.toString() ?? '';
    final sinAgendar =
        !n.agenda.containsKey(id) && taller.startsWith('Sin agendar');
    final abierto = est != 'atendido';
    final mensaje = p['mensaje']?.toString() ?? '';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.grey.withOpacity(0.3)),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
              child: Text(
                  sinAgendar
                      ? '${nt('t_sinAgendar')} · ID ${_idBonito(id)}'
                      : taller,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            Text(
                '${_kEstadoPedido[est] != null ? nt(_kEstadoPedido[est]!) : est} · ${_haceCuanto(p['creado'])}',
                style: TextStyle(
                    fontSize: 12, color: est == 'enviado' ? _kAmbar : _kGris)),
          ]),
          if (!sinAgendar)
            Text('ID ${_idBonito(id)}',
                style: const TextStyle(fontSize: 12, color: _kGris)),
          if (mensaje.isNotEmpty) Text('«$mensaje»').marginOnly(top: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (sinAgendar)
                TextButton(
                    onPressed: () => _nervaDialogoTaller(id: id),
                    child: Text(nt('e_alta'))),
              TextButton(
                  onPressed: () {
                    cerrar();
                    abrirPestanaChat(sala: 't:$id');
                  },
                  child: const Text('Chat')),
              if (abierto)
                TextButton(
                    onPressed: () => n.marcar(num_, 'atendido'),
                    child: Text(nt('t_marcarAtendido'))),
              if (abierto)
                ElevatedButton(
                  onPressed: () {
                    cerrar();
                    n.marcar(num_, 'conectando');
                    connect(context, id);
                  },
                  child: Text(nt('t_conectar')),
                ).marginOnly(left: 6),
            ],
          ).marginOnly(top: 4),
        ],
      ),
    );
  }

  /// Equipos: los que esperan el alta, los registrados (= la agenda: nombre del taller) y los rechazados.
  /// Es lo mismo que la pestaña «Equipos» de la ventana principal (NervaEquiposLista).
  void _dialogoAgenda() {
    n.cargarAgenda();
    gFFI.dialogManager.show((setState, close, context) {
      return CustomAlertDialog(
        title: Text(nt('t_agenda')),
        contentBoxConstraints:
            const BoxConstraints(minWidth: 680, maxWidth: 680, maxHeight: 540),
        content: SingleChildScrollView(child: NervaEquiposLista(cerrar: close)),
        actions: [
          dialogButton(nt('t_agregar'),
              onPressed: () => _nervaDialogoTaller(), isOutline: true),
          dialogButton(nt('t_cerrar'), onPressed: close),
        ],
        onCancel: close,
      );
    });
  }
}

/// NERVA DESK: los equipos que esperan el alta (arriba, en ámbar), los registrados (la agenda, con su estado en línea)
/// y los rechazados. Se usa en el diálogo «Equipos» y en la pestaña «Equipos» de la ventana principal.
/// filtro: buscar por nombre o ID (en la pestaña, el buscador de arriba). cerrar: cierra el diálogo antes de conectar.
class NervaEquiposLista extends StatelessWidget {
  final VoidCallback? cerrar;
  final RxString? filtro;
  const NervaEquiposLista({Key? key, this.cerrar, this.filtro})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final n = NervaDesk.i;
    Widget titulo(String t, {Color? color}) => Text(t,
            style: TextStyle(fontWeight: FontWeight.w600, color: color))
        .marginOnly(top: 4, bottom: 4);
    return Obx(() {
      final q = (filtro?.value ?? '').trim().toLowerCase();
      final qId = q.replaceAll(' ', '');
      bool coincide(String id, String nombre) =>
          q.isEmpty ||
          nombre.toLowerCase().contains(q) ||
          (qId.isNotEmpty && id.contains(qId));
      final ahora = DateTime.now().millisecondsSinceEpoch;
      final filas = n.agenda.entries
          .where((f) => coincide(f.key, f.value['nombre']?.toString() ?? ''))
          .toList()
        ..sort((a, b) => (a.value['nombre'] ?? '')
            .toString()
            .toLowerCase()
            .compareTo((b.value['nombre'] ?? '').toString().toLowerCase()));
      // equipos que consultaron la central en los últimos 30 días y todavía no están dados de alta ni rechazados
      final limite = DateTime.now()
          .subtract(const Duration(days: 30))
          .millisecondsSinceEpoch;
      final nuevos = n.vistos.entries
          .where((v) =>
              !n.agenda.containsKey(v.key) &&
              !n.rechazados.containsKey(v.key) &&
              v.value > limite &&
              coincide(v.key, ''))
          .toList()
        ..sort((a, b) => b.value - a.value);
      final rechazados = n.rechazados.keys
          .where((k) => !n.agenda.containsKey(k) && coincide(k, ''))
          .toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (nuevos.isNotEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                  color: _kAmbar.withOpacity(0.08),
                  border: Border.all(color: _kAmbar.withOpacity(0.5)),
                  borderRadius: BorderRadius.circular(8)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  titulo(
                      nt('t_pendientesN')
                          .replaceAll('{n}', '${nuevos.length}'),
                      color: _kAmbar),
                  Text(nt('t_ayudaPend'),
                          style: const TextStyle(fontSize: 12, color: _kGris))
                      .marginOnly(bottom: 4),
                  ...nuevos.map((v) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.lock_clock_outlined,
                            color: _kAmbar, size: 20),
                        title: Text('ID ${_idBonito(v.key)}'),
                        subtitle: _detalleConVersion(
                            '${nt('t_visto')} ${_haceCuanto(v.value)}',
                            n.versionesEquipos[v.key],
                            n.versionEstable.value),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          TextButton(
                              onPressed: () {
                                cerrar?.call();
                                connect(context, v.key);
                              },
                              child: Text(nt('t_conectar'))),
                          TextButton(
                              onPressed: () => n.rechazar(v.key),
                              child: Text(nt('t_rechazar'))),
                          ElevatedButton(
                              onPressed: () => _nervaDialogoTaller(id: v.key),
                              child: Text(nt('e_alta'))),
                        ]),
                      )),
                ],
              ),
            ),
          titulo(nt('e_registrados')),
          if (n.agenda.isEmpty)
            Text(nt('t_sinTalleres')).marginOnly(bottom: 8)
          else if (filas.isEmpty)
            Text(nt('e_sinResultados').replaceAll('{q}', q),
                    style: const TextStyle(color: _kGris))
                .marginOnly(bottom: 8),
          ...filas.map((f) {
            final v = f.value;
            final visto = n.vistos[f.key];
            final linea = visto != null && ahora - visto < 75000;
            final detalle = [
              'ID ${_idBonito(f.key)}',
              linea
                  ? nt('t_enLinea')
                  : visto == null
                      ? nt('t_fuera')
                      : '${nt('t_visto')} ${_haceCuanto(visto)}',
              if (v['idioma'] != null)
                kNervaNombreIdioma[v['idioma']] ?? v['idioma'],
            ].join(' · ');
            return ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              minLeadingWidth: 14,
              leading: Container(
                width: 10,
                height: 10,
                margin: const EdgeInsets.only(left: 4, top: 6),
                decoration: BoxDecoration(
                    color: linea ? _kVerde : _kGris.withOpacity(0.5),
                    shape: BoxShape.circle),
              ),
              title: Text(v['nombre']?.toString() ?? ''),
              subtitle: _detalleConVersion(detalle, n.versionesEquipos[f.key],
                  n.versionEstable.value),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                _botonDirectorio(f.key),
                TextButton(
                    onPressed: () {
                      cerrar?.call();
                      connect(context, f.key);
                    },
                    child: Text(nt('t_conectar'))),
                TextButton(
                    onPressed: () {
                      cerrar?.call();
                      abrirPestanaChat(sala: 't:${f.key}');
                    },
                    child: const Text('Chat')),
                TextButton(
                    onPressed: () => _nervaDialogoTaller(
                        id: f.key,
                        nombre: v['nombre']?.toString() ?? '',
                        idioma: v['idioma']?.toString()),
                    child: Text(nt('t_editar'))),
                TextButton(
                    onPressed: () => _nervaConfirmarQuitar(
                        f.key, v['nombre']?.toString() ?? ''),
                    child: Text(nt('t_quitarAut'),
                        style: const TextStyle(color: _kRojo))),
              ]),
            );
          }),
          if (rechazados.isNotEmpty) ...[
            const Divider(),
            titulo(nt('t_rechazados'), color: _kGris),
            ...rechazados.map((id) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('ID ${_idBonito(id)}',
                      style: const TextStyle(color: _kGris)),
                  trailing: TextButton(
                      onPressed: () => _nervaDialogoTaller(id: id),
                      child: Text(nt('e_alta'))),
                )),
          ],
        ],
      );
    });
  }
}

/// NERVA DESK: pestaña «Equipos» de la ventana principal del técnico (en lugar de «Dispositivos accesibles», que
/// pide un servidor Pro). Usa el buscador de arriba (nombre o ID) y se actualiza cada 30 s.
class NervaEquiposTab extends StatefulWidget {
  const NervaEquiposTab({Key? key}) : super(key: key);

  @override
  State<NervaEquiposTab> createState() => _NervaEquiposTabState();
}

class _NervaEquiposTabState extends State<NervaEquiposTab> {
  Timer? _reloj;

  @override
  void initState() {
    super.initState();
    NervaDesk.i.cargarAgenda();
    _reloj = Timer.periodic(
        const Duration(seconds: 30), (_) => NervaDesk.i.cargarAgenda());
  }

  @override
  void dispose() {
    _reloj?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: const EdgeInsets.only(right: 12),
        child: NervaEquiposLista(filtro: peerSearchText),
      );
}

/// NERVA DESK: barra lateral del técnico, debajo de su tarjeta: cada solicitud de asistencia que espera (nueva o
/// vista), grande, con Conectar, Chat y Marcar atendido. Al conectarse sale de la lista (la central solo manda las
/// que esperan). Sin solicitudes (o en un taller) no ocupa nada.
class NervaPedidosLateral extends StatelessWidget {
  const NervaPedidosLateral({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final n = NervaDesk.i;
    return Obx(() {
      if (!n.esTecnico.value) return const SizedBox.shrink();
      final lista = n.pedidos
          .where((p) => p['estado'] == 'enviado' || p['estado'] == 'visto')
          .toList();
      if (lista.isEmpty) return const SizedBox.shrink();
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        children: [
          Row(children: [
            const Icon(Icons.notifications_active, size: 18, color: _kAmbar),
            const SizedBox(width: 6),
            Expanded(
              child: Text('${nt('t_pedidosTitulo')} (${lista.length})',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontWeight: FontWeight.w600, color: _kAmbar)),
            ),
          ]).marginOnly(bottom: 8),
          ...lista.map((p) => _tarjetaPedido(context, p)),
        ],
      );
    });
  }

  Widget _tarjetaPedido(BuildContext context, Map<String, dynamic> p) {
    final n = NervaDesk.i;
    final id = p['id']?.toString() ?? '';
    final num_ = (p['n'] as num?)?.toInt() ?? 0;
    final taller = p['taller']?.toString() ?? '';
    final mensaje = p['mensaje']?.toString() ?? '';
    final nuevo = p['estado'] == 'enviado';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      decoration: BoxDecoration(
        color: _kAmbar.withOpacity(nuevo ? 0.14 : 0.07),
        border: Border.all(color: _kAmbar, width: nuevo ? 1.6 : 1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
              child: Text(nt('t_pideAsistencia'),
                  style: const TextStyle(fontSize: 12, color: _kAmbar)),
            ),
            Text(_haceCuanto(p['creado']),
                style: const TextStyle(fontSize: 12, color: _kGris)),
          ]),
          Text(taller.isEmpty ? 'ID ${_idBonito(id)}' : taller,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w700))
              .marginOnly(top: 2),
          Text('ID ${_idBonito(id)}',
              style: const TextStyle(fontSize: 12, color: _kGris)),
          if (mensaje.isNotEmpty)
            Text('«$mensaje»', maxLines: 3, overflow: TextOverflow.ellipsis)
                .marginOnly(top: 4),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () {
                n.marcar(num_, 'conectando');
                connect(context, id);
              },
              icon: const Icon(Icons.desktop_windows_outlined, size: 16),
              label: Text(nt('t_conectar')),
            ),
          ),
          Row(children: [
            TextButton(
                onPressed: () => abrirPestanaChat(sala: 't:$id'),
                child: const Text('Chat')),
            const Spacer(),
            TextButton(
                onPressed: () => n.marcar(num_, 'atendido'),
                child: Text(nt('t_marcarAtendido'),
                    style: const TextStyle(fontSize: 12, color: _kGris))),
          ]),
        ],
      ),
    );
  }
}

/// «Agendar» un equipo en el Directorio del técnico; si ya está, «Agendado» (tocarlo lo quita del directorio).
Widget _botonDirectorio(String id) {
  final n = NervaDesk.i;
  final esta = n.directorio.contains(id);
  return Tooltip(
    message: esta ? nt('d_quitar') : nt('d_agendar'),
    child: TextButton.icon(
      onPressed: () => n.cambiarDirectorio(id, quitar: esta),
      icon: Icon(esta ? Icons.bookmark_added : Icons.bookmark_add_outlined,
          size: 18),
      label: Text(esta ? nt('d_agendado') : nt('d_agendar')),
    ),
  );
}

/// NERVA DESK: pestaña «Directorio» del técnico: los equipos que agendó desde «Equipos» (cada técnico el suyo, en
/// la central; sin la cuenta de RustDesk). Usa el buscador de arriba (nombre o ID) y se actualiza cada 30 s.
class NervaDirectorioTab extends StatefulWidget {
  const NervaDirectorioTab({Key? key}) : super(key: key);

  @override
  State<NervaDirectorioTab> createState() => _NervaDirectorioTabState();
}

class _NervaDirectorioTabState extends State<NervaDirectorioTab> {
  Timer? _reloj;

  @override
  void initState() {
    super.initState();
    NervaDesk.i.cargarAgenda();
    _reloj = Timer.periodic(
        const Duration(seconds: 30), (_) => NervaDesk.i.cargarAgenda());
  }

  @override
  void dispose() {
    _reloj?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = NervaDesk.i;
    return SingleChildScrollView(
      padding: const EdgeInsets.only(right: 12),
      child: Obx(() {
        final q = peerSearchText.value.trim().toLowerCase();
        final qId = q.replaceAll(' ', '');
        final ahora = DateTime.now().millisecondsSinceEpoch;
        // solo los que siguen autorizados (si a uno le quitan el alta, sale; si vuelve, reaparece)
        final ids = n.directorio.where((id) => n.agenda.containsKey(id)).toList();
        String nombre(String id) => n.agenda[id]?['nombre']?.toString() ?? '';
        final filas = ids
            .where((id) =>
                q.isEmpty ||
                nombre(id).toLowerCase().contains(q) ||
                (qId.isNotEmpty && id.contains(qId)))
            .toList()
          ..sort((a, b) =>
              nombre(a).toLowerCase().compareTo(nombre(b).toLowerCase()));
        if (ids.isEmpty) {
          return Text(nt('d_vacio').replaceAll('{e}', nt('t_agenda')),
                  style: const TextStyle(color: _kGris))
              .marginOnly(top: 8);
        }
        if (filas.isEmpty) {
          return Text(nt('e_sinResultados').replaceAll('{q}', q),
                  style: const TextStyle(color: _kGris))
              .marginOnly(top: 8);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: filas.map((id) {
            final v = n.agenda[id] ?? const {};
            final visto = n.vistos[id];
            final linea = visto != null && ahora - visto < 75000;
            final detalle = [
              'ID ${_idBonito(id)}',
              linea
                  ? nt('t_enLinea')
                  : visto == null
                      ? nt('t_fuera')
                      : '${nt('t_visto')} ${_haceCuanto(visto)}',
              if (v['idioma'] != null)
                kNervaNombreIdioma[v['idioma']] ?? v['idioma'],
            ].join(' · ');
            return ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              minLeadingWidth: 14,
              leading: Container(
                width: 10,
                height: 10,
                margin: const EdgeInsets.only(left: 4, top: 6),
                decoration: BoxDecoration(
                    color: linea ? _kVerde : _kGris.withOpacity(0.5),
                    shape: BoxShape.circle),
              ),
              title: Text(nombre(id)),
              subtitle: _detalleConVersion(
                  detalle, n.versionesEquipos[id], n.versionEstable.value),
              onTap: () => connect(context, id),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                TextButton(
                    onPressed: () => abrirPestanaChat(sala: 't:$id'),
                    child: const Text('Chat')),
                IconButton(
                    tooltip: nt('d_quitar'),
                    onPressed: () => n.cambiarDirectorio(id, quitar: true),
                    icon: const Icon(Icons.bookmark_remove_outlined,
                        size: 20, color: _kGris)),
                ElevatedButton(
                        onPressed: () => connect(context, id),
                        child: Text(nt('t_conectar')))
                    .marginOnly(left: 4),
              ]),
            );
          }).toList(),
        );
      }),
    );
  }
}

/// Quitarle el alta a un taller (sale de la agenda: queda bloqueado al instante).
void _nervaConfirmarQuitar(String id, String nombre) {
  gFFI.dialogManager.show((setState, close, context) {
    Future<void> quitar() async {
      close();
      await NervaDesk.i.agendar(id, '', '', null);
    }

    return CustomAlertDialog(
      title: Text(nt('t_quitarAut')),
      content: Text(nt('t_confQuitar').replaceAll(
          '{n}', nombre.isEmpty ? 'ID ${_idBonito(id)}' : nombre)),
      actions: [
        dialogButton(nt('cancelar'), onPressed: close, isOutline: true),
        dialogButton(nt('t_quitarAut'), onPressed: quitar),
      ],
      onSubmit: quitar,
      onCancel: close,
    );
  });
}

/// Dar de alta un equipo: solo el nombre del taller (el idioma sale del Windows del taller; sin id, se escribe el ID).
/// Editar uno registrado: el nombre y el idioma (el país, si tenía, se conserva).
void _nervaDialogoTaller({String id = '', String nombre = '', String? idioma}) {
  final n = NervaDesk.i;
  final cId = TextEditingController(text: _idBonito(id));
  final cNombre = TextEditingController(text: nombre);
  var idi = idioma;
  var error = '';
  final existente = id.isNotEmpty && n.agenda.containsKey(id);
  gFFI.dialogManager.show((setState, close, context) {
    Future<void> guardar() async {
      final i = cId.text.replaceAll(' ', '');
      if (!RegExp(r'^\d{6,12}$').hasMatch(i)) {
        setState(() => error = nt('t_idMal'));
        return;
      }
      if (cNombre.text.trim().isEmpty) {
        setState(() => error = nt('t_faltaNombre'));
        return;
      }
      final ok = await n.agendar(i, cNombre.text.trim(), null, idi,
          conIdioma: existente);
      if (ok) {
        close();
      } else {
        setState(() => error = nt('t_noGuardo'));
      }
    }

    return CustomAlertDialog(
      title: Text(existente ? nt('t_editarTaller') : nt('e_altaTitulo')),
      content: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: cId,
              readOnly: id.isNotEmpty,
              autofocus: id.isEmpty,
              decoration: InputDecoration(labelText: nt('t_idNerva')),
            ),
            TextField(
              controller: cNombre,
              autofocus: id.isNotEmpty,
              maxLength: 80,
              decoration: InputDecoration(labelText: nt('e_nombre')),
              onSubmitted: (_) => guardar(),
            ),
            if (existente)
              DropdownButtonFormField<String?>(
                value: idi,
                decoration: InputDecoration(labelText: nt('t_idiomaTaller')),
                items: [
                  DropdownMenuItem<String?>(
                      value: null, child: Text(nt('t_segunWindows'))),
                  ...kNervaIdiomas.map((l) => DropdownMenuItem<String?>(
                      value: l, child: Text(kNervaNombreIdioma[l] ?? l))),
                ],
                onChanged: (v) => setState(() => idi = v),
              ),
            if (error.isNotEmpty)
              Text(error, style: const TextStyle(color: _kRojo))
                  .marginOnly(top: 8),
          ],
        ),
      ),
      actions: [
        dialogButton(nt('cancelar'), onPressed: close, isOutline: true),
        dialogButton(existente ? nt('t_guardar') : nt('e_alta'),
            onPressed: guardar),
      ],
      onSubmit: guardar,
      onCancel: close,
    );
  });
}

/// Panel derecho de la ventana principal para los talleres (en lugar del cuadro para conectarse a otro equipo, que es
/// solo para técnicos): cómo pedir asistencia o, sin autorizar, el aviso con su ID.
class NervaInicioTaller extends StatelessWidget {
  const NervaInicioTaller({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final n = NervaDesk.i;
    final tenue = Theme.of(context).textTheme.titleLarge?.color?.withOpacity(0.6);
    Widget paso(int i, String texto) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                  border: Border.all(color: _kAzul), shape: BoxShape.circle),
              child: Text('$i', style: const TextStyle(color: _kAzul, fontSize: 12)),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(texto, style: const TextStyle(fontSize: 15)).marginOnly(top: 2)),
          ],
        ).marginOnly(bottom: 16);
    return Obx(() {
      final pendiente = n.autorizado.value == false;
      final id = n.miIdTexto.value;
      return Padding(
        padding: const EdgeInsets.fromLTRB(48, 56, 48, 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: pendiente
                ? [
                    const Icon(Icons.lock_clock_outlined, size: 40, color: _kAmbar),
                    const SizedBox(height: 16),
                    Text(nt('p_titulo'),
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 12),
                    Text(nt('p_texto'), style: TextStyle(fontSize: 15, color: tenue)),
                    const SizedBox(height: 12),
                    if (id.isNotEmpty)
                      SelectableText(_idBonito(id),
                          style: const TextStyle(
                              fontSize: 32, fontWeight: FontWeight.w600, letterSpacing: 2)),
                    const SizedBox(height: 12),
                    Text(nt('p_auto'), style: TextStyle(fontSize: 14, color: tenue)),
                  ]
                : [
                    Text(nt('w_titulo'),
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 24),
                    paso(1, nt('w_paso1')
                        .replaceAll('{t}', nt('titulo'))
                        .replaceAll('{s}', nt('solicitar'))),
                    paso(2, nt('w_paso2')),
                    paso(3, nt('w_paso3')
                        .replaceAll('{t}', nt('titulo'))
                        .replaceAll('{m}', nt('m_movil'))),
                  ],
          ),
        ),
      );
    });
  }
}