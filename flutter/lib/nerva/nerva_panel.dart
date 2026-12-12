// NERVA DESK: tarjeta "Soporte Nerva" del panel izquierdo y sus diálogos.
// Taller: estado del técnico + "Solicitar asistencia". Técnico: Disponible/Ocupado, pedidos y agenda.
// La interfaz del técnico queda en español (la usa solo él); la del taller sigue el idioma de la PC.
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../common.dart';
import 'nerva_desk.dart';

const Color _kVerde = Color(0xFF3FB950);
const Color _kAmbar = Color(0xFFD29922);
const Color _kGris = Color(0xFF8B949E);
const Color _kRojo = Color(0xFFE5534B);

Color _colorEstado(String e) {
  if (e == 'disponible') return _kVerde;
  if (e == 'ocupado') return _kAmbar;
  if (e == 'clavemala') return _kRojo;
  return _kGris;
}

String _haceCuanto(dynamic ms) {
  if (ms is! num) return '';
  final d = DateTime.now()
      .difference(DateTime.fromMillisecondsSinceEpoch(ms.toInt()));
  if (d.inMinutes < 1) return 'recién';
  if (d.inMinutes < 60) return 'hace ${d.inMinutes} min';
  if (d.inHours < 24) return 'hace ${d.inHours} h';
  return 'hace ${d.inDays} d';
}

String _idBonito(String id) =>
    id.replaceAllMapped(RegExp(r'(\d{3})(?=\d)'), (m) => '${m[1]} ');

const Map<String, String> _kEstadoPedido = {
  'enviado': 'Nuevo',
  'visto': 'Visto',
  'conectando': 'Conectando',
  'atendido': 'Atendido',
};

class NervaPanel extends StatefulWidget {
  const NervaPanel({Key? key}) : super(key: key);

  @override
  State<NervaPanel> createState() => _NervaPanelState();
}

class _NervaPanelState extends State<NervaPanel> {
  final NervaDesk n = NervaDesk.i;

  @override
  void initState() {
    super.initState();
    n.iniciar();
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
          Text(titulo, style: TextStyle(fontSize: 14, color: tenue)),
          PopupMenuButton<String>(
            padding: EdgeInsets.zero,
            iconSize: 16,
            tooltip: '',
            icon: Icon(Icons.more_vert, size: 16, color: tenue),
            itemBuilder: (_) => items,
            onSelected: _menu,
          ),
        ],
      ),
    );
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

  // ---------------- Taller ----------------

  Widget _taller(BuildContext context, Color? tenue) {
    final e = n.estado.value;
    final p = n.pedidoEstado.value;
    final enCurso = p == 'enviado' || p == 'visto' || p == 'conectando';
    final puede =
        (e == 'disponible' || e == 'ocupado') && !n.enviando.value && !enCurso;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _encabezado(nt('titulo'), tenue, const [
          PopupMenuItem(value: 'tecnico', child: Text('Acceso técnico')),
        ]),
        _lineaEstado(nt(e), _colorEstado(e)),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: puede ? _dialogoPedido : null,
            child: n.enviando.value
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
                      fontSize: 12, color: p == 'conectando' ? _kVerde : tenue))
              .marginOnly(top: 6),
        if (n.pedidoError.value.isNotEmpty)
          Text(n.pedidoError.value,
                  style: const TextStyle(fontSize: 12, color: _kRojo))
              .marginOnly(top: 6),
      ],
    );
  }

  void _dialogoPedido() {
    final c = TextEditingController();
    gFFI.dialogManager.show((setState, close, context) {
      Future<void> enviar() async {
        close();
        await n.pedir(c.text.trim());
      }

      return CustomAlertDialog(
        title: Text(nt('solicitar')),
        content: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 420),
          child: TextField(
            controller: c,
            autofocus: true,
            maxLength: 300,
            minLines: 2,
            maxLines: 4,
            decoration: InputDecoration(labelText: nt('mensaje')),
          ),
        ),
        actions: [
          dialogButton(nt('cancelar'), onPressed: close, isOutline: true),
          dialogButton(nt('enviar'), onPressed: enviar),
        ],
        onCancel: close,
      );
    });
  }

  // ---------------- Técnico ----------------

  Widget _tecnico(BuildContext context, Color? tenue) {
    final e = n.estado.value;
    String texto;
    if (e == 'sincentral') {
      texto = 'Sin conexión con la central';
    } else if (e == 'clavemala') {
      texto = 'La central rechazó la clave';
    } else if (e == 'cargando') {
      texto = 'Conectando…';
    } else {
      texto = 'Los talleres te ven: ${e == 'fuera' ? 'fuera de línea' : e}';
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
        _encabezado('Soporte Nerva · técnico', tenue, const [
          PopupMenuItem(value: 'agenda', child: Text('Agenda de talleres')),
          PopupMenuItem(value: 'salir', child: Text('Salir del modo técnico')),
        ]),
        _lineaEstado(texto, _colorEstado(e)),
        Row(children: [
          opcion('disponible', 'Disponible'),
          const SizedBox(width: 6),
          opcion('ocupado', 'Ocupado'),
        ]),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            style: pend > 0
                ? ElevatedButton.styleFrom(backgroundColor: _kAmbar)
                : null,
            onPressed: _dialogoPedidos,
            child: Text(pend > 0 ? 'Pedidos pendientes: $pend' : 'Pedidos'),
          ),
        ).marginOnly(top: 6),
      ],
    );
  }

  void _menu(String opcion) {
    if (opcion == 'tecnico') _dialogoClave();
    if (opcion == 'agenda') _dialogoAgenda();
    if (opcion == 'salir') n.salirTecnico();
  }

  void _dialogoClave() {
    final c = TextEditingController();
    var error = '';
    var probando = false;
    gFFI.dialogManager.show((setState, close, context) {
      Future<void> probar() async {
        setState(() {
          probando = true;
          error = '';
        });
        final r = await n.activarTecnico(c.text);
        if (r == null) {
          close();
        } else {
          setState(() {
            probando = false;
            error = r;
          });
        }
      }

      return CustomAlertDialog(
        title: const Text('Acceso técnico'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 420),
          child: TextField(
            controller: c,
            autofocus: true,
            obscureText: true,
            decoration: InputDecoration(
                labelText: 'Clave de técnico',
                errorText: error.isEmpty ? null : error),
            onSubmitted: (_) => probar(),
          ),
        ),
        actions: [
          dialogButton('Cancelar', onPressed: close, isOutline: true),
          dialogButton('Entrar', onPressed: probando ? null : probar),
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
        title: const Text('Pedidos de asistencia'),
        contentBoxConstraints:
            const BoxConstraints(minWidth: 560, maxWidth: 560, maxHeight: 460),
        content: Obx(() {
          final lista = n.pedidos.toList();
          if (lista.isEmpty) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Text('No hay pedidos en los últimos 7 días.'),
            );
          }
          return SingleChildScrollView(
            child: Column(
              children: lista.map((p) => _filaPedido(p, close)).toList(),
            ),
          );
        }),
        actions: [
          dialogButton('Agenda', onPressed: _dialogoAgenda, isOutline: true),
          dialogButton('Cerrar', onPressed: close),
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
                  sinAgendar ? 'Sin agendar · ID ${_idBonito(id)}' : taller,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            Text('${_kEstadoPedido[est] ?? est} · ${_haceCuanto(p['creado'])}',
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
                    onPressed: () => _dialogoTaller(id: id),
                    child: const Text('Agendar')),
              if (abierto)
                TextButton(
                    onPressed: () => n.marcar(num_, 'atendido'),
                    child: const Text('Marcar atendido')),
              if (abierto)
                ElevatedButton(
                  onPressed: () {
                    cerrar();
                    n.marcar(num_, 'conectando');
                    connect(context, id);
                  },
                  child: const Text('Conectar'),
                ).marginOnly(left: 6),
            ],
          ).marginOnly(top: 4),
        ],
      ),
    );
  }

  void _dialogoAgenda() {
    n.cargarAgenda();
    gFFI.dialogManager.show((setState, close, context) {
      return CustomAlertDialog(
        title: const Text('Agenda de talleres'),
        contentBoxConstraints:
            const BoxConstraints(minWidth: 560, maxWidth: 560, maxHeight: 460),
        content: Obx(() {
          final filas = n.agenda.entries.toList()
            ..sort((a, b) => (a.value['nombre'] ?? '')
                .toString()
                .toLowerCase()
                .compareTo((b.value['nombre'] ?? '').toString().toLowerCase()));
          // equipos que consultaron la central en los últimos 30 días y todavía no tienen nombre
          final limite = DateTime.now()
              .subtract(const Duration(days: 30))
              .millisecondsSinceEpoch;
          final nuevos = n.vistos.entries
              .where((v) => !n.agenda.containsKey(v.key) && v.value > limite)
              .toList()
            ..sort((a, b) => b.value - a.value);
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (filas.isEmpty)
                  const Text('Todavía no hay talleres agendados.')
                      .marginOnly(bottom: 8),
                ...filas.map((f) {
                  final v = f.value;
                  final detalle = [
                    'ID ${_idBonito(f.key)}',
                    if ((v['pais'] ?? '').toString().isNotEmpty) v['pais'],
                    if (v['idioma'] != null)
                      kNervaNombreIdioma[v['idioma']] ?? v['idioma'],
                  ].join(' · ');
                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(v['nombre']?.toString() ?? ''),
                    subtitle: Text(detalle),
                    trailing: TextButton(
                        onPressed: () => _dialogoTaller(
                            id: f.key,
                            nombre: v['nombre']?.toString() ?? '',
                            pais: v['pais']?.toString() ?? '',
                            idioma: v['idioma']?.toString()),
                        child: const Text('Editar')),
                  );
                }),
                if (nuevos.isNotEmpty) ...[
                  const Divider(),
                  const Text('Equipos con Nerva Desk sin agendar',
                          style: TextStyle(fontWeight: FontWeight.w600))
                      .marginOnly(top: 4, bottom: 4),
                  ...nuevos.map((v) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text('ID ${_idBonito(v.key)}'),
                        subtitle: Text('Visto ${_haceCuanto(v.value)}'),
                        trailing: TextButton(
                            onPressed: () => _dialogoTaller(id: v.key),
                            child: const Text('Agendar')),
                      )),
                ],
              ],
            ),
          );
        }),
        actions: [
          dialogButton('Agregar',
              onPressed: () => _dialogoTaller(), isOutline: true),
          dialogButton('Cerrar', onPressed: close),
        ],
        onCancel: close,
      );
    });
  }

  void _dialogoTaller(
      {String id = '', String nombre = '', String pais = '', String? idioma}) {
    final cId = TextEditingController(text: _idBonito(id));
    final cNombre = TextEditingController(text: nombre);
    final cPais = TextEditingController(text: pais);
    var idi = idioma;
    var error = '';
    final existente = id.isNotEmpty && n.agenda.containsKey(id);
    gFFI.dialogManager.show((setState, close, context) {
      Future<void> guardar() async {
        final i = cId.text.replaceAll(' ', '');
        if (!RegExp(r'^\d{6,12}$').hasMatch(i)) {
          setState(() =>
              error = 'El ID tiene que ser el número que muestra Nerva Desk');
          return;
        }
        if (cNombre.text.trim().isEmpty) {
          setState(() => error = 'Falta el nombre del taller');
          return;
        }
        final ok =
            await n.agendar(i, cNombre.text.trim(), cPais.text.trim(), idi);
        if (ok) {
          close();
        } else {
          setState(() => error = 'La central no lo guardó. Probá de nuevo.');
        }
      }

      Future<void> borrar() async {
        if (await n.agendar(id, '', '', null)) close();
      }

      return CustomAlertDialog(
        title: Text(existente ? 'Editar taller' : 'Agendar taller'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: cId,
                readOnly: id.isNotEmpty,
                decoration:
                    const InputDecoration(labelText: 'ID de Nerva Desk'),
              ),
              TextField(
                controller: cNombre,
                autofocus: true,
                maxLength: 80,
                decoration: const InputDecoration(labelText: 'Taller'),
              ),
              TextField(
                controller: cPais,
                maxLength: 40,
                decoration: const InputDecoration(labelText: 'País'),
              ),
              DropdownButtonFormField<String?>(
                value: idi,
                decoration:
                    const InputDecoration(labelText: 'Idioma del taller'),
                items: [
                  const DropdownMenuItem<String?>(
                      value: null, child: Text('Según su Windows')),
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
          if (existente)
            dialogButton('Borrar', onPressed: borrar, isOutline: true),
          dialogButton('Cancelar', onPressed: close, isOutline: true),
          dialogButton('Guardar', onPressed: guardar),
        ],
        onCancel: close,
      );
    });
  }
}
