// NERVA DESK: actualizaciones desde la central propia (desk.devwdg.com), sin reinstalar a mano.
// La central publica la última versión (GET /api/version: número, notas y tamaño + SHA-256 del .msi y del .exe;
// los técnicos ven además la versión "de prueba"). Si es más nueva que esta, el panel muestra el aviso con el
// botón Actualizar:
// - Programa instalado: baja el .msi, comprueba tamaño y SHA-256 y lo instala con msiexec /passive (Windows pide
//   permiso). El instalador cierra NervaDesk, reemplaza los archivos y lo vuelve a abrir.
// - Portable (lo abre el empaquetador, que deja su ruta en NERVA_PORTABLE_EXE): baja el .exe nuevo, lo comprueba,
//   se cierra y un script reemplaza el archivo original y lo abre.
// El número de versión lo pone la compilación (input "version" del workflow) en kNervaVersion.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';

import 'nerva_desk.dart';

const int kNervaVersion = 18;

// Reemplaza el portable: espera a que se cierre NervaDesk, cierra lo que quede corriendo desde la carpeta donde se
// descomprime el portable, copia el .exe nuevo encima del original y lo abre. Si no puede escribir ahí, lo deja en el
// Escritorio.
const String _kScriptPortable = r'''
param([int]$Proceso, [string]$Nuevo, [string]$Original, [string]$Carpeta)
$ErrorActionPreference = 'SilentlyContinue'
Wait-Process -Id $Proceso -Timeout 30
$c = $Carpeta.TrimEnd('\') + '\'
Get-Process | Where-Object { $_.Path -and $_.Path.StartsWith($c, [System.StringComparison]::OrdinalIgnoreCase) } | Stop-Process -Force
Start-Sleep -Seconds 2
$destino = $Original
try { Copy-Item -LiteralPath $Nuevo -Destination $Original -Force -ErrorAction Stop }
catch {
  $destino = Join-Path ([Environment]::GetFolderPath('Desktop')) 'NervaDesk.exe'
  Copy-Item -LiteralPath $Nuevo -Destination $destino -Force
}
Start-Process -FilePath $destino
''';

class NervaUpdate {
  NervaUpdate._();
  static final NervaUpdate i = NervaUpdate._();

  /// Versión nueva: {version, fecha, notas: {es,it,fr,en}, msi: {sha256, size}, exe: {...}}; null = está al día.
  final nueva = Rxn<Map<String, dynamic>>();

  /// '' | descargando | instalando | reabrir | error
  final estado = ''.obs;
  final progreso = 0.0.obs;
  final error = ''.obs;

  bool _iniciado = false;
  Timer? _timer;
  Timer? _vigia;

  static String get _portable => Platform.environment['NERVA_PORTABLE_EXE'] ?? '';
  bool get esPortable => _portable.isNotEmpty;
  String get _tipo => esPortable ? 'exe' : 'msi';
  bool get ocupado => estado.value == 'descargando' || estado.value == 'instalando';

  void iniciar() {
    if (_iniciado || !Platform.isWindows) return;
    _iniciado = true;
    // lo que quedó de una actualización anterior (después de un rato: el instalador puede seguir terminando)
    Timer(const Duration(minutes: 3), () {
      if (!ocupado) _borrarCarpeta();
    });
    Timer(const Duration(seconds: 15), consultar);
    _timer = Timer.periodic(const Duration(hours: 3), (_) => consultar());
  }

  void detener() {
    _timer?.cancel();
    _vigia?.cancel();
    _iniciado = false;
  }

  /// Notas de la versión nueva en el idioma de esta PC.
  String notas() {
    final n = nueva.value?['notas'];
    if (n is! Map) return '';
    return (n[nervaIdioma()] ?? n['en'] ?? n['es'] ?? '').toString();
  }

  Future<Directory> _carpeta() async {
    final t = await getTemporaryDirectory();
    return Directory('${t.path}${Platform.pathSeparator}NervaDesk-actualizacion');
  }

  Future<void> _borrarCarpeta() async {
    try {
      final d = await _carpeta();
      if (await d.exists()) await d.delete(recursive: true);
    } catch (_) {}
  }

  Map<String, String> _cabeceras() {
    final h = <String, String>{'X-ND-Clave': kNervaClaveApp, 'User-Agent': 'NervaDesk'};
    final t = NervaDesk.i.claveTecnico;
    if (t.isNotEmpty) h['X-ND-Tecnico'] = t;
    return h;
  }

  Future<void> consultar() async {
    if (!Platform.isWindows || ocupado) return;
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final id = await NervaDesk.i.miId();
      final req = await c.getUrl(Uri.parse(
          '$kNervaCentral/api/version?id=$id&v=$kNervaVersion&tipo=$_tipo'));
      _cabeceras().forEach(req.headers.set);
      final res = await req.close().timeout(const Duration(seconds: 30));
      final txt = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) return;
      final j = jsonDecode(txt);
      if (j is! Map<String, dynamic>) return;
      final v = (j['version'] as num?)?.toInt() ?? 0;
      final a = j[_tipo];
      final sirve = v > kNervaVersion &&
          a is Map &&
          a['sha256'] is String &&
          a['size'] is num &&
          (a['size'] as num) > 0;
      if (ocupado) return;
      nueva.value = sirve ? j : null;
      if (!sirve && estado.value != 'reabrir') estado.value = '';
    } catch (_) {
      // sin conexión: se vuelve a consultar más tarde
    } finally {
      c.close(force: true);
    }
  }

  Future<void> actualizar() async {
    final j = nueva.value;
    if (j == null || ocupado || !Platform.isWindows) return;
    final v = (j['version'] as num).toInt();
    final a = j[_tipo] as Map;
    final sha = a['sha256'].toString().toLowerCase();
    final size = (a['size'] as num).toInt();
    estado.value = 'descargando';
    progreso.value = 0;
    error.value = '';
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final dir = await _carpeta();
      await dir.create(recursive: true);
      final f = File('${dir.path}${Platform.pathSeparator}NervaDesk.$_tipo');
      final id = await NervaDesk.i.miId();
      final req = await c
          .getUrl(Uri.parse('$kNervaCentral/api/descarga/$_tipo?v=$v&id=$id'));
      _cabeceras().forEach(req.headers.set);
      final res = await req.close().timeout(const Duration(seconds: 60));
      if (res.statusCode != 200) {
        await res.drain<void>();
        throw 'HTTP ${res.statusCode}';
      }
      final out = f.openWrite();
      var n = 0;
      try {
        await for (final b in res.timeout(const Duration(seconds: 60))) {
          n += b.length;
          if (n > size) throw 'tamaño';
          out.add(b);
          progreso.value = n / size;
        }
      } finally {
        await out.close();
      }
      if (n != size) throw 'tamaño';
      final hash = (await sha256.bind(f.openRead()).first).toString();
      if (hash != sha) throw 'SHA-256';
      estado.value = 'instalando';
      if (esPortable) {
        await _reemplazarPortable(f);
      } else {
        await _instalarMsi(dir);
      }
    } catch (_) {
      estado.value = 'error';
      error.value = nt('u_error');
    } finally {
      c.close(force: true);
    }
  }

  /// msiexec desde un .cmd aparte (sigue aunque este programa se cierre) que deja el código de salida en
  /// resultado.txt: si la instalación sigue, el instalador cierra NervaDesk; si no (permiso cancelado, error), se avisa.
  Future<void> _instalarMsi(Directory dir) async {
    final sep = Platform.pathSeparator;
    final script = File('${dir.path}${sep}actualizar.cmd');
    final resultado = File('${dir.path}${sep}resultado.txt');
    if (await resultado.exists()) await resultado.delete();
    await script.writeAsString('@echo off\r\n'
        'msiexec.exe /i "%~dp0NervaDesk.msi" /passive REBOOT=ReallySuppress /norestart\r\n'
        '>"%~dp0resultado.txt" echo %errorlevel%\r\n');
    await Process.start('cmd.exe', ['/d', '/c', script.path],
        mode: ProcessStartMode.detached);
    final hasta = DateTime.now().add(const Duration(minutes: 20));
    _vigia?.cancel();
    _vigia = Timer.periodic(const Duration(seconds: 2), (t) async {
      if (DateTime.now().isAfter(hasta)) {
        t.cancel();
        estado.value = 'error';
        error.value = nt('u_error');
        return;
      }
      if (!await resultado.exists()) return;
      final cod = int.tryParse((await resultado.readAsString()).trim()) ?? -1;
      t.cancel();
      if (cod == 0 || cod == 3010 || cod == 1641) {
        // instalada, pero este programa sigue abierto: hay que reabrirlo
        estado.value = 'reabrir';
      } else {
        estado.value = 'error';
        error.value = cod == 1602 || cod == 1625
            ? nt('u_cancelado')
            : '${nt('u_error')} ($cod)';
      }
    });
  }

  Future<void> _reemplazarPortable(File nuevo) async {
    // carpeta donde el empaquetador descomprime el portable (%LOCALAPPDATA%\nervadesk): ahí corre este programa
    final carpeta = File(Platform.resolvedExecutable).parent.path;
    final local = (Platform.environment['LOCALAPPDATA'] ?? '').toLowerCase();
    if (local.isEmpty || !carpeta.toLowerCase().startsWith(local)) {
      throw 'carpeta del portable';
    }
    final script =
        File('${nuevo.parent.path}${Platform.pathSeparator}reemplazar.ps1');
    await script.writeAsString(_kScriptPortable);
    await Process.start(
        'powershell.exe',
        [
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-WindowStyle',
          'Hidden',
          '-File',
          script.path,
          '-Proceso',
          '$pid',
          '-Nuevo',
          nuevo.path,
          '-Original',
          _portable,
          '-Carpeta',
          carpeta,
        ],
        mode: ProcessStartMode.detached);
    await Future.delayed(const Duration(milliseconds: 800));
    exit(0);
  }
}
