// NERVA DESK: recorte de la captura de la pantalla del otro equipo, al estilo Lightshot. Al apretar Impr Pant en una
// sesión (o «Tomar captura de pantalla» del menú) la captura se ve en toda la ventana: se arrastra para elegir la
// parte; Enter, doble clic o «Copiar y guardar» la confirman; Enter sin elegir nada (o «Toda la pantalla») usa la
// captura entera; Esc cancela. Lo que se elige lo guarda nervaGuardarCaptura (nerva_desk.dart).
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../common.dart' show globalKey;
import 'nerva_desk.dart' show nt;

const _kAzul = Color(0xFF008ACE);

bool _abierto = false;

/// true mientras se está eligiendo un recorte (una captura nueva en ese momento se descarta).
bool get nervaRecorteAbierto => _abierto;

/// Muestra la captura [png] para elegir la parte. Devuelve el PNG de la parte elegida ([png] tal cual si se eligió
/// toda la pantalla) o null si se canceló. Si no hay ventana donde mostrarla, devuelve [png].
Future<Uint8List?> nervaRecortarCaptura(Uint8List png) async {
  final ctx = globalKey.currentContext;
  if (ctx == null) return png;
  final codec = await ui.instantiateImageCodec(png);
  final img = (await codec.getNextFrame()).image;
  codec.dispose();
  _abierto = true;
  try {
    final sel = await showGeneralDialog<Rect>(
      context: ctx,
      barrierDismissible: false,
      barrierColor: Colors.black,
      transitionDuration: Duration.zero,
      pageBuilder: (_, __, ___) => _Recorte(img: img),
    );
    if (sel == null) return null;
    final x = sel.left.round(), y = sel.top.round();
    final w = math.min(sel.width.round(), img.width - x);
    final h = math.min(sel.height.round(), img.height - y);
    if (w <= 0 || h <= 0) return null;
    if (x == 0 && y == 0 && w == img.width && h == img.height) return png;
    final rec = ui.PictureRecorder();
    Canvas(rec).drawImageRect(
        img,
        Rect.fromLTWH(x.toDouble(), y.toDouble(), w.toDouble(), h.toDouble()),
        Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        Paint()
          ..filterQuality = FilterQuality.none
          ..isAntiAlias = false);
    final pic = rec.endRecording();
    final parte = await pic.toImage(w, h);
    pic.dispose();
    final datos = await parte.toByteData(format: ui.ImageByteFormat.png);
    parte.dispose();
    if (datos == null) throw StateError('png');
    return datos.buffer.asUint8List();
  } finally {
    _abierto = false;
    img.dispose();
  }
}

class _Recorte extends StatefulWidget {
  final ui.Image img;
  const _Recorte({required this.img});

  @override
  State<_Recorte> createState() => _RecorteState();
}

class _RecorteState extends State<_Recorte> {
  Offset? _a, _b; // puntas de la selección, en píxeles de la captura
  bool _arrastrando = false;
  bool _cerrado = false;
  Rect _vista = Rect.zero; // dónde se dibuja la captura en la ventana
  double _esc = 1;

  double get _w => widget.img.width.toDouble();
  double get _h => widget.img.height.toDouble();

  /// La parte elegida, en píxeles enteros de la captura (null si todavía no hay o fue solo un clic).
  Rect? get _sel {
    final a = _a, b = _b;
    if (a == null || b == null) return null;
    final r = Rect.fromLTRB(
        math.min(a.dx, b.dx).floorToDouble(),
        math.min(a.dy, b.dy).floorToDouble(),
        math.max(a.dx, b.dx).ceilToDouble(),
        math.max(a.dy, b.dy).ceilToDouble());
    if (r.width < 4 || r.height < 4) return null;
    return r;
  }

  Offset _enCaptura(Offset p) => Offset(
      ((p.dx - _vista.left) / _esc).clamp(0.0, _w).toDouble(),
      ((p.dy - _vista.top) / _esc).clamp(0.0, _h).toDouble());

  Rect _enVista(Rect r) => Rect.fromLTRB(
      _vista.left + r.left * _esc,
      _vista.top + r.top * _esc,
      _vista.left + r.right * _esc,
      _vista.top + r.bottom * _esc);

  void _cerrar(Rect? r) {
    if (_cerrado) return;
    _cerrado = true;
    Navigator.of(context).pop(r);
  }

  void _listo() => _cerrar(_sel ?? Rect.fromLTWH(0, 0, _w, _h));
  void _toda() => _cerrar(Rect.fromLTWH(0, 0, _w, _h));
  void _cancelar() => _cerrar(null);

  KeyEventResult _tecla(FocusNode _, KeyEvent e) {
    if (e is KeyDownEvent) {
      final k = e.logicalKey;
      if (k == LogicalKeyboardKey.escape) {
        _cancelar();
      } else if (k == LogicalKeyboardKey.enter ||
          k == LogicalKeyboardKey.numpadEnter ||
          (k == LogicalKeyboardKey.keyC &&
              HardwareKeyboard.instance.isControlPressed)) {
        _listo();
      }
    }
    // ninguna tecla le llega a la sesión mientras se elige
    return KeyEventResult.handled;
  }

  Widget _boton(String texto, IconData icono, VoidCallback alTocar,
      {bool principal = false}) {
    final estilo = principal
        ? ElevatedButton.styleFrom(
            backgroundColor: _kAzul, foregroundColor: Colors.white)
        : TextButton.styleFrom(foregroundColor: Colors.white);
    return principal
        ? ElevatedButton.icon(
            style: estilo,
            onPressed: alTocar,
            icon: Icon(icono, size: 18),
            label: Text(texto))
        : TextButton.icon(
            style: estilo,
            onPressed: alTocar,
            icon: Icon(icono, size: 18),
            label: Text(texto));
  }

  Widget _tarjeta(Widget hijo) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xF01E2228),
          borderRadius: BorderRadius.circular(8),
          boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 8)],
        ),
        child: hijo,
      );

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: _tecla,
      child: Material(
        color: Colors.black,
        child: LayoutBuilder(builder: (context, c) {
          _esc = math.min(1.0, math.min(c.maxWidth / _w, c.maxHeight / _h));
          final vw = _w * _esc, vh = _h * _esc;
          _vista = Rect.fromLTWH(
              (c.maxWidth - vw) / 2, (c.maxHeight - vh) / 2, vw, vh);
          final sel = _sel;
          final sv = sel == null ? null : _enVista(sel);
          double xBarra = 0, yBarra = 0;
          if (sv != null) {
            xBarra = math.max(8.0, math.min(sv.right - 300, c.maxWidth - 308));
            yBarra = sv.bottom + 8;
            if (yBarra + 48 > c.maxHeight) yBarra = sv.top - 56;
            if (yBarra < 8) yBarra = math.max(8.0, sv.bottom - 56);
          }
          return Stack(children: [
            Positioned.fill(
              child: MouseRegion(
                cursor: SystemMouseCursors.precise,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  dragStartBehavior: DragStartBehavior.down,
                  onPanStart: (d) => setState(() {
                    _arrastrando = true;
                    _a = _enCaptura(d.localPosition);
                    _b = _a;
                  }),
                  onPanUpdate: (d) =>
                      setState(() => _b = _enCaptura(d.localPosition)),
                  onPanEnd: (_) => setState(() => _arrastrando = false),
                  onPanCancel: () => setState(() => _arrastrando = false),
                  onDoubleTap: _listo,
                  child: CustomPaint(
                      painter: _Pintor(widget.img, _vista, sv),
                      size: Size(c.maxWidth, c.maxHeight)),
                ),
              ),
            ),
            if (sv == null)
              Positioned(
                top: 16,
                left: 0,
                right: 0,
                child: Center(
                  child: _tarjeta(Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(nt('rec_ayuda'),
                        style:
                            const TextStyle(color: Colors.white, fontSize: 14)),
                    const SizedBox(width: 16),
                    _boton(nt('rec_toda'), Icons.fullscreen, _toda,
                        principal: true),
                    const SizedBox(width: 6),
                    _boton(nt('cancelar'), Icons.close, _cancelar),
                  ])),
                ),
              ),
            if (sv != null)
              Positioned(
                left: sv.left,
                top: sv.top >= 26 ? sv.top - 26 : sv.top + 4,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  decoration: BoxDecoration(
                      color: const Color(0xE0000000),
                      borderRadius: BorderRadius.circular(4)),
                  child: Text(
                      '${sel!.width.toInt()} × ${sel.height.toInt()}',
                      style:
                          const TextStyle(color: Colors.white, fontSize: 12)),
                ),
              ),
            if (sv != null && !_arrastrando)
              Positioned(
                left: xBarra,
                top: yBarra,
                child: _tarjeta(Row(mainAxisSize: MainAxisSize.min, children: [
                  _boton(nt('rec_listo'), Icons.check, _listo, principal: true),
                  const SizedBox(width: 6),
                  _boton(nt('cancelar'), Icons.close, _cancelar),
                ])),
              ),
          ]);
        }),
      ),
    );
  }
}

class _Pintor extends CustomPainter {
  final ui.Image img;
  final Rect vista;
  final Rect? sel;
  _Pintor(this.img, this.vista, this.sel);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawImageRect(
        img,
        Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
        vista,
        Paint()..filterQuality = FilterQuality.medium);
    final todo = Offset.zero & size;
    final sombra = Paint()..color = const Color(0x80000000);
    final s = sel;
    if (s == null) {
      canvas.drawRect(todo, sombra);
      return;
    }
    canvas.drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(todo)
          ..addRect(s),
        sombra);
    canvas.drawRect(
        s.inflate(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = _kAzul);
  }

  @override
  bool shouldRepaint(_Pintor o) =>
      o.img != img || o.vista != vista || o.sel != sel;
}
