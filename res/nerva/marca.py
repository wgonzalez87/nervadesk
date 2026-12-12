#!/usr/bin/env python3
# NervaDesk: genera iconos, logo y gráficos del instalador a partir del logo oficial de Nerva (nerva.eco).
#  - Marca: "V" azul (safari-pinned-tab.svg, trazada con potrace) -> se redibuja limpia (envolvente convexa + simplificación).
#  - Logotipo: "NERVA" vectorial (nerva_move_ahead.svg, sin el lema). "DESK" se dibuja con la misma geometría
#    (trazo 5-5,5, altura 25, chaflanes 5x3) para que lea como una sola palabra de la marca.
# Uso: marca.py <carpeta con los svg bajados> <salida> <vista previa>
import math, os, subprocess, sys
from PIL import Image

SRC, OUT, VISTA = sys.argv[1], sys.argv[2], sys.argv[3]
AZUL = '#008ace'
os.makedirs(OUT, exist_ok=True); os.makedirs(VISTA, exist_ok=True)

def rsvg(svg, png, w=None, h=None):
    tmp = png + '.svg'
    open(tmp, 'w', encoding='utf-8').write(svg)
    args = ['rsvg-convert', tmp, '-o', png]
    if w: args += ['-w', str(w)]
    if h: args += ['-h', str(h)]
    subprocess.run(args, check=True)
    os.remove(tmp)

# ---------- 1. marca limpia ----------
pot = open(os.path.join(SRC, 'safari-pinned-tab.svg'), encoding='utf-8').read()
N = 1200
rsvg(pot, '/tmp/nd-pot.png', N, N)
a = Image.open('/tmp/nd-pot.png').convert('RGBA').split()[3]
px = a.load()
cols = [sum(1 for y in range(0, N, 4) if px[x, y] > 128) for x in range(N)]
xs = [x for x in range(N) if cols[x]]
# columna vacía entre las dos barras
medio = [x for x in range(xs[0], xs[-1]) if cols[x] == 0 and N * 0.3 < x < N * 0.7]
corte = (medio[0] + medio[-1]) // 2

def hull(pts):
    pts = sorted(set(pts))
    def cross(o, a, b): return (a[0]-o[0])*(b[1]-o[1]) - (a[1]-o[1])*(b[0]-o[0])
    lo, up = [], []
    for p in pts:
        while len(lo) >= 2 and cross(lo[-2], lo[-1], p) <= 0: lo.pop()
        lo.append(p)
    for p in reversed(pts):
        while len(up) >= 2 and cross(up[-2], up[-1], p) <= 0: up.pop()
        up.append(p)
    return lo[:-1] + up[:-1]

def dp(pts, tol):
    if len(pts) < 3: return pts
    a, b = pts[0], pts[-1]
    def dist(p):
        dx, dy = b[0]-a[0], b[1]-a[1]
        n = math.hypot(dx, dy) or 1
        return abs(dy*p[0] - dx*p[1] + b[0]*a[1] - b[1]*a[0]) / n
    i, dmax = max(((i, dist(p)) for i, p in enumerate(pts[1:-1], 1)), key=lambda t: t[1])
    if dmax > tol:
        return dp(pts[:i+1], tol)[:-1] + dp(pts[i:], tol)
    return [a, b]

def poligono(x0, x1):
    pts = []
    for y in range(N):
        fila = [x for x in range(x0, x1) if px[x, y] > 128]
        if fila: pts += [(fila[0], y), (fila[-1] + 1, y)]
    h = hull(pts)
    # cerrar el anillo empezando por el punto más alejado para que la simplificación no corte esquinas
    k = max(range(len(h)), key=lambda i: h[i][0] + h[i][1])
    h = h[k:] + h[:k]
    # partir el anillo en dos tramos por el punto más lejano al inicio
    j = max(range(len(h)), key=lambda i: math.hypot(h[i][0] - h[0][0], h[i][1] - h[0][1]))
    return dp(h[:j + 1], 6)[:-1] + dp(h[j:] + [h[0]], 6)[:-1]

barras = [poligono(0, corte), poligono(corte, N)]
todos = [p for b in barras for p in b]
mx0, my0 = min(p[0] for p in todos), min(p[1] for p in todos)
mx1, my1 = max(p[0] for p in todos), max(p[1] for p in todos)
MW, MH = mx1 - mx0, my1 - my0
def path_barras(ox=0, oy=0, esc=1.0):
    return ''.join('M' + ' L'.join(f'{ox+(x-mx0)*esc:.2f},{oy+(y-my0)*esc:.2f}' for x, y in b) + 'Z' for b in barras)
print('marca: vértices', [len(b) for b in barras], 'tamaño', MW, MH)

def svg_marca(lado, margen=0.06, color=AZUL):
    util = lado * (1 - 2 * margen)
    esc = util / max(MW, MH)
    ox = (lado - MW * esc) / 2; oy = (lado - MH * esc) / 2
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{lado}" height="{lado}" viewBox="0 0 {lado} {lado}">'
            f'<path fill="{color}" d="{path_barras(ox, oy, esc)}"/></svg>')

# ---------- 2. logotipo NERVA + DESK ----------
NERVA = [  # del svg oficial, ya llevado a y 0..25
    ('M36.071,166.831H66.028v-4.913H41.55v-5.087H58.984v-4.957H41.55v-4.913H66.028v-5.13H36.071Z', 2.581),
    ('M137.591,146.744v5.131h19v-5.131Zm-5.478-1.913,4.956-3h19.87l5.131,3v22h-5.479v-10h-19v10h-5.478Z', 9.453),
    ('M129.39,143.439l-13.913,23.392v-10l9-15Z', 8.263),
    ('M105.461,141.831l8.957,15v10L100.5,143.439Z', 7.192),
    ('M74.781,146.962v4.913h19v-4.913ZM69.3,141.831H94.129l5.131,3V152.4l-4.087,1.956,4.087,2.131V166.83H93.781v-9.869h-19v9.869H69.3Z', 4.959),
    ('M0,141.831H4.957l19.522,17.956V141.831h5.478v25H24.826L5.478,148.7v18.13H0Z', 0),
]
NERVA_W = 171.523
def g_nerva(color):
    return ''.join(f'<path fill="{color}" fill-rule="evenodd" transform="translate({tx} -141.831)" d="{d}"/>' for d, tx in NERVA)

ANCHO_LETRA, ESP = 29.957, 5.65
DESK = {
    'D': 'M0,0H24.826l5.131,3V22l-5.131,3H0Z M5.478,5H24.478V20H5.478Z',
    'E': 'M0,0H29.957V5.13H5.479V9.957H22.913V14.913H5.479V20.087H29.957V25H0Z',
    'S': 'M0,3L4.956,0H29.957V5H5.478V10H24.826l5.131,3V22l-5.131,3H0V20H24.478V15H5.131L0,12Z',
    'K': 'M0,0H5.478V25H0Z M5.478,8.5L19.957,0H29.957L8.66,12.5L29.957,25H19.957L5.478,16.5Z',
}
DESK_W = 4 * ANCHO_LETRA + 3 * ESP
def g_desk(color):
    return ''.join(f'<path fill="{color}" fill-rule="evenodd" transform="translate({i*(ANCHO_LETRA+ESP):.3f} 0)" d="{DESK[c]}"/>'
                   for i, c in enumerate('DESK'))

def svg_logo_linea(color_nerva, color_desk, alto_px, gap=13.0, pad=1.0):
    w = pad + NERVA_W + gap + DESK_W + pad; h = 25 + 2 * pad
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{w*alto_px/h:.0f}" height="{alto_px}" viewBox="0 0 {w:.3f} {h}">'
            f'<g transform="translate({pad} {pad})">{g_nerva(color_nerva)}</g>'
            f'<g transform="translate({pad+NERVA_W+gap:.3f} {pad})">{g_desk(color_desk)}</g></svg>')

def svg_logo_apilado(color_nerva, color_desk, alto_px, esc_desk=0.62, gap=7.0, pad=1.0):
    dw = DESK_W * esc_desk; dh = 25 * esc_desk
    w = pad + NERVA_W + pad; h = pad + 25 + gap + dh + pad
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{w*alto_px/h:.0f}" height="{alto_px}" viewBox="0 0 {w:.3f} {h:.3f}">'
            f'<g transform="translate({pad} {pad})">{g_nerva(color_nerva)}</g>'
            f'<g transform="translate({pad+NERVA_W-dw:.3f} {pad+25+gap:.3f}) scale({esc_desk})">{g_desk(color_desk)}</g></svg>')

# ---------- 3. archivos ----------
# icono (marca sola, fondo transparente)
open(os.path.join(OUT, 'icon.svg'), 'w', encoding='utf-8').write(svg_marca(256))
tam = {}
for s in (16, 20, 24, 32, 40, 48, 64, 128, 256, 512):
    # en tamaños chicos, menos margen para que la V no se pierda
    m = 0.02 if s <= 24 else (0.04 if s <= 48 else 0.06)
    rsvg(svg_marca(s, m), f'/tmp/nd-i{s}.png', s, s)
    tam[s] = Image.open(f'/tmp/nd-i{s}.png').convert('RGBA')
tam[512].save(os.path.join(OUT, 'icon.png'))
for nombre, sizes in (('icon.ico', [16, 20, 24, 32, 40, 48, 64, 128, 256]), ('tray-icon.ico', [16, 20, 24, 32, 40, 48, 64])):
    tam[256 if nombre == 'icon.ico' else 64].save(os.path.join(OUT, nombre), format='ICO',
        sizes=[(s, s) for s in sizes], append_images=[tam[s] for s in sizes])
for s, n in ((32, '32x32.png'), (64, '64x64.png'), (128, '128x128.png'), (256, '128x128@2x.png')):
    tam[s].save(os.path.join(OUT, n))

# logo de la pantalla principal (se muestra dentro de 300x60, panel de 200 px): versión apilada, a 3x
rsvg(svg_logo_apilado('#1a1a1a', AZUL, 180), os.path.join(OUT, 'logo_light.png'))
rsvg(svg_logo_apilado('#ffffff', AZUL, 180), os.path.join(OUT, 'logo_dark.png'))
open(os.path.join(OUT, 'logo-linea.svg'), 'w', encoding='utf-8').write(svg_logo_linea('#1a1a1a', AZUL, 50))

# instalador: banner 493x58 (blanco, marca a la derecha) y diálogo 493x312 (panel izquierdo de 164 px)
ban = (f'<svg xmlns="http://www.w3.org/2000/svg" width="493" height="58" viewBox="0 0 493 58">'
       f'<rect width="493" height="58" fill="#ffffff"/>'
       f'<g transform="translate(446 11)">{svg_marca(36, 0).split(">",1)[1].rsplit("</svg>",1)[0]}</g></svg>')
rsvg(ban, '/tmp/nd-ban.png', 493, 58)
dlg_logo_w = 120; esc = dlg_logo_w / NERVA_W
dlg = (f'<svg xmlns="http://www.w3.org/2000/svg" width="493" height="312" viewBox="0 0 493 312">'
       f'<rect width="493" height="312" fill="#ffffff"/><rect width="164" height="312" fill="#16191d"/>'
       f'<g transform="translate({(164-90)/2} 70)">{svg_marca(90, 0).split(">",1)[1].rsplit("</svg>",1)[0]}</g>'
       f'<g transform="translate({(164-dlg_logo_w)/2:.2f} 190) scale({esc:.5f})">{g_nerva("#ffffff")}</g>'
       f'<g transform="translate({(164-dlg_logo_w)/2 + dlg_logo_w - DESK_W*esc*0.62:.2f} {190 + (25+7)*esc:.2f}) scale({esc*0.62:.5f})">{g_desk(AZUL)}</g>'
       f'</svg>')
rsvg(dlg, '/tmp/nd-dlg.png', 493, 312)
for src, dst in (('/tmp/nd-ban.png', 'WixUIBannerBmp.bmp'), ('/tmp/nd-dlg.png', 'WixUIDialogBmp.bmp')):
    im = Image.open(src).convert('RGBA'); fondo = Image.new('RGB', im.size, (255, 255, 255)); fondo.paste(im, mask=im.split()[3])
    fondo.save(os.path.join(OUT, dst), format='BMP')

# ---------- 4. vista previa ----------
prev = Image.new('RGB', (900, 640), (240, 240, 240))
claro = Image.new('RGB', (440, 120), (255, 255, 255)); oscuro = Image.new('RGB', (440, 120), (36, 36, 36))
for lienzo, f in ((claro, 'logo_light.png'), (oscuro, 'logo_dark.png')):
    lg = Image.open(os.path.join(OUT, f)).convert('RGBA'); lg.thumbnail((176, 60))
    lienzo.paste(lg, (12, 30), lg)
    lg2 = Image.open(os.path.join(OUT, f)).convert('RGBA'); lg2.thumbnail((240, 90))
    lienzo.paste(lg2, (200, 15), lg2)
prev.paste(claro, (10, 10)); prev.paste(oscuro, (450, 10))
x = 10
for s in (16, 24, 32, 48, 64, 128):
    for fondo, yy in (((255, 255, 255), 140), ((32, 32, 32), 280)):
        c = Image.new('RGB', (s + 10, s + 10), fondo); c.paste(tam[s], (5, 5), tam[s]); prev.paste(c, (x, yy))
    x += s + 20
prev.paste(Image.open(os.path.join(OUT, 'WixUIBannerBmp.bmp')), (10, 420))
dl = Image.open(os.path.join(OUT, 'WixUIDialogBmp.bmp')).resize((246, 156)); prev.paste(dl, (520, 420))
lin = '/tmp/nd-linea.png'; rsvg(svg_logo_linea('#1a1a1a', AZUL, 40), lin)
li = Image.open(lin).convert('RGBA'); prev.paste(li, (10, 500), li)
prev.save(os.path.join(VISTA, 'vista-marca.png'))
print('listo:', sorted(os.listdir(OUT)))
