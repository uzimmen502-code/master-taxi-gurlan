"""«Ўзбекистон темир йўллари» (ЎТЙ) логотипи — AVA учун қўлда тузилган вектор нусха.

Эга қарори (2026-12-14): «ЛОГОТИПни айнан ўхшаш қилиб ўзинг чиз» — расмий
вектор файл йўқ, шунинг учун логотип railway.uz расмий сайтидаги
logo.png (896×1164) намунаси бўйича қайта чизилди. Координаталар ўша расмдан
ўлчанган (чегаралар ≤1 px), олтин/бронза градиентлари асл пикселлардан олинган.
Натижа: assets/images/services/service_railway_uty.svg («Поезд чипталари» карточкаси).

Ишлатиш:  python3 -I tools/make_railway_uty_logo_svg.py assets/images/services/service_railway_uty.svg
Python стандарт кутубхонаси ва numpy етарли.
"""
import sys
import numpy as np

# Асл логотипдан олинган ранглар (градиент ўқи userSpaceOnUse координаталарида).
GOLD = dict(axis=[288.2, 90.2, 614.5, 1094.3], stops=[(0.0208, '#D9B716'), (0.0625, '#947C16'), (0.1042, '#9F7F24'), (0.1458, '#7D6914'), (0.1875, '#C8A128'), (0.2292, '#E4B95E'), (0.2708, '#DAB13A'), (0.3125, '#997A3A'), (0.3542, '#896C3D'), (0.3958, '#947549'), (0.4375, '#9A764F'), (0.4792, '#9E7B52'), (0.5208, '#AC8654'), (0.5625, '#BB9358'), (0.6042, '#B28A52'), (0.6458, '#A68141'), (0.6875, '#9B793A'), (0.7292, '#A48038'), (0.7708, '#B18B36'), (0.8125, '#BA9130'), (0.8542, '#BC9323'), (0.8958, '#B79015'), (0.9375, '#A07D08'), (0.9792, '#D6AB06')])
BRONZE = dict(axis=[490.8, 174.5, 394.7, 1089.1], stops=[(0.0208, '#8A6F16'), (0.0625, '#81691E'), (0.1042, '#907325'), (0.1458, '#7E662B'), (0.1875, '#8E7236'), (0.2292, '#90743E'), (0.2708, '#937444'), (0.3125, '#9A7A4C'), (0.3542, '#846645'), (0.3958, '#9A7853'), (0.4375, '#8A6A4C'), (0.4792, '#AE865C'), (0.5208, '#97754F'), (0.5625, '#957348'), (0.6042, '#B38A51'), (0.6458, '#BC914D'), (0.6875, '#BE9445'), (0.7292, '#BC933A'), (0.7708, '#B48D30'), (0.8125, '#B28B28'), (0.8542, '#B99221'), (0.8958, '#977713'), (0.9375, '#BB9411'), (0.9792, '#A48207')])
FLAG_BLUE, FLAG_GREEN = '#0D81B2', '#088F28'

# ---- ўлчанган параметрлар ----
OUTLINE = ('M447.5 37.5 L330 155 L162 155 L162 323.5 L43 442.5 L162 561.5 L162 840.3 '
           'A286 286 0 0 0 734 840.3 L734 561.5 L853 442.5 L734 323.5 L734 155 L565 155 Z')
STROKE_W = 35
RAYS = [((448.2, 436.5), (447.5, 37.5)), ((448.2, 436.5), (330, 155)), ((448.2, 436.5), (162, 155)),
        ((448.2, 436.5), (162, 323.5)), ((448.2, 436.5), (565, 155)), ((448.2, 436.7), (582.5, 303.6)), ((582.5, 303.6), (734, 155)),
        ((448.2, 436.5), (734, 323.5))]
RAY_W = 10
# қанот эгрилари: x(y) = c0*y^3 + c1*y^2 + c2*y + c3 (асл расмдан мослаштирилган)
OUTER_L = [3.6150964290170474e-06, -0.0007529966379063465, -1.3125246303342257, 682.0457471680464]
INNER_L = [2.4401643643554344e-06, 0.0008545899040946219, -2.0806691478344583, 798.737820883011]
OUTER_R = [-4.692676895957757e-06, 0.002312785356107499, 0.5418437541854865, 346.06803702900277]
INNER_R = [-2.771042387870061e-06, -0.00038782249839817084, 1.834094255804855, 146.19865278023298]
STRIPES = [('blue', 446.5, 474.5), ('white', 484.5, 507.5), ('green', 518.5, 550.5)]
WING_TOP, WING_BOTTOM = 444.0, 559.8
RING = (448.2, 441.8, 129.55, 32.9)
SUN = (448.2, 443.0, 50.0, 53.6)
HORIZON = (43, 853, 442.0, 9)
BLOB = (582.5, 319.2, 18.8)
HOOK_O = (605.412, 310.966, 44.48)
HOOK_I = (608.280, 303.253, 33.19)
U_CX = 449.5
U_OUT = dict(xl=321.5, yc=856.5, k1=0.7125, k2=0.6125, yb=961.0)
U_IN = dict(xl=364.5, yc=843.5, k1=0.6, k2=0.8625, yb=930.5)
U_TOP = 695.5
T_BAR = (338.0, 617.5, 557.5, 647.5)
T_STEM = (429.5, 647.0, 465.5, 878.5)
STEM = (431.5, 935.0, 467.5, 1109.0)

def f(v):
    s = f'{v:.1f}'
    return s[:-2] if s.endswith('.0') else s

def poly_x(c, y):
    return float(np.polyval(c, y))

def bez_from_poly(c, ya, yb):
    """x(y) кубик кўпҳади [ya,yb] оралиғида — аниқ кубик Безье бўлаги."""
    s = np.array([0, 1/3, 2/3, 1.0]); ys = ya + (yb - ya) * s
    xs = np.array([poly_x(c, y) for y in ys])
    Bm = np.array([[(1-t)**3, 3*(1-t)**2*t, 3*(1-t)*t**2, t**3] for t in s])
    bx = np.linalg.solve(Bm, xs)
    by = [ya + (yb - ya) * k / 3 for k in range(4)]
    return [(bx[i], by[i]) for i in range(4)]

def seg_c(b):
    return f'C{f(b[1][0])} {f(b[1][1])} {f(b[2][0])} {f(b[2][1])} {f(b[3][0])} {f(b[3][1])}'

def rev(b):
    return b[::-1]

# ---- рангланиш ----
PAINT = dict(outline='url(#gold)', ray='url(#bronze)', wing='url(#gold)', horizon='url(#gold)',
             ring='url(#bronze)', sun='url(#bronze)', crescent='url(#bronze)', tbar='url(#bronze)',
             u='url(#bronze)', stem='url(#bronze)', blue=FLAG_BLUE, white='#FFFFFF', green=FLAG_GREEN)

out = []
o = out.append
o('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 896 1164" width="896" height="1164">')
o('<!-- «Ўзбекистон темир йўллари» логотипи: AVA учун қўлда тузилган вектор нусха '
  '(эга қарори 2026-12-14). Намуна: railway.uz расмий логотипи. Генератор: tools/make_railway_uty_logo_svg.py -->')
o('<defs>')
for gid, g in (('gold', GOLD), ('bronze', BRONZE)):
    x1, y1, x2, y2 = g['axis']
    stops = ''.join(f'<stop offset="{off:.3f}" stop-color="{col}"/>' for off, col in g['stops'])
    o(f'<linearGradient id="{gid}" gradientUnits="userSpaceOnUse" x1="{f(x1)}" y1="{f(y1)}" x2="{f(x2)}" y2="{f(y2)}">{stops}</linearGradient>')
o('</defs>')

# 1) ички оқ майдон
o(f'<path d="{OUTLINE}" fill="#FFFFFF"/>')
# 2) нурлар (чети контур остида қолади)
for (x1, y1), (x2, y2) in RAYS:
    o(f'<line x1="{f(x1)}" y1="{f(y1)}" x2="{f(x2)}" y2="{f(y2)}" stroke="{PAINT["ray"]}" stroke-width="{RAY_W}"/>')
# 3) ташқи контур (юлдуз + қалқон)
o(f'<path d="{OUTLINE}" fill="none" stroke="{PAINT["outline"]}" stroke-width="{STROKE_W}" stroke-linejoin="miter" stroke-miterlimit="4"/>')
# 4) қанотлар: олтин асос + байроқ йўллари (контурнинг ички ярмини ёпади)
def wing(side):
    outer = OUTER_L if side == 'L' else OUTER_R
    inner = INNER_L if side == 'L' else INNER_R
    diag = (lambda y: y - 394.5) if side == 'L' else (lambda y: 1290.5 - y)   # йўлларнинг ташқи чети (45°)
    base_diag = (lambda y: 43 + (y - 442.5)) if side == 'L' else (lambda y: 853 - (y - 442.5))
    bo = bez_from_poly(outer, WING_TOP, WING_BOTTOM)
    d = (f'M{f(base_diag(WING_TOP))} {f(WING_TOP)} L{f(bo[0][0])} {f(bo[0][1])} {seg_c(bo)} '
         f'L{f(base_diag(WING_BOTTOM))} {f(WING_BOTTOM)} Z')
    o(f'<path d="{d}" fill="{PAINT["wing"]}"/>')
    for name, ya, yb in STRIPES:
        bi = bez_from_poly(inner, ya, yb)
        d = (f'M{f(diag(ya))} {f(ya)} L{f(bi[0][0])} {f(bi[0][1])} {seg_c(bi)} '
             f'L{f(diag(yb))} {f(yb)} Z')
        o(f'<path d="{d}" fill="{PAINT[name]}"/>')
wing('L'); wing('R')
# 5) уфқ чизиғи
x1, x2, y, w = HORIZON
o(f'<line x1="{f(x1)}" y1="{f(y)}" x2="{f(x2)}" y2="{f(y)}" stroke="{PAINT["horizon"]}" stroke-width="{w}"/>')
# 6) ғилдирак ҳалқаси
cx, cy, r, w = RING
o(f'<circle cx="{f(cx)}" cy="{f(cy)}" r="{r:.2f}" fill="none" stroke="{PAINT["ring"]}" stroke-width="{w}"/>')
# 7) чиқаётган қуёш (ярим эллипс, уфқ устида)
cx, cy, rx, ry = SUN
o(f'<path d="M{f(cx-rx)} 446 L{f(cx-rx)} {f(cy)} A{f(rx)} {f(ry)} 0 0 1 {f(cx+rx)} {f(cy)} L{f(cx+rx)} 446 Z" fill="{PAINT["sun"]}"/>')
# 8) ўроқсимон белги: доира + ингичкалашиб борувчи дум (икки айлана оралиғи)
bx, by, br = BLOB
o(f'<circle cx="{f(bx)}" cy="{f(by)}" r="{f(br)}" fill="{PAINT["crescent"]}"/>')
ox, oy, orr = HOOK_O; ix, iy, ir = HOOK_I
tip_x = 598.5
def circ_y_top(cx, cy, r, x):
    return cy - (r*r - (x-cx)**2) ** 0.5
def circ_x_left(cx, cy, r, y):
    return cx - (r*r - (y-cy)**2) ** 0.5
p_tip_o = (tip_x, circ_y_top(ox, oy, orr, tip_x))
p_low_o = (circ_x_left(ox, oy, orr, 318.0), 318.0)
p_low_i = (circ_x_left(ix, iy, ir, 312.0), 312.0)
p_tip_i = (tip_x, circ_y_top(ix, iy, ir, tip_x))
o(f'<path d="M{f(p_tip_o[0])} {f(p_tip_o[1])} A{orr:.1f} {orr:.1f} 0 0 0 {f(p_low_o[0])} {f(p_low_o[1])} '
  f'L{f(p_low_i[0])} {f(p_low_i[1])} A{ir:.1f} {ir:.1f} 0 0 1 {f(p_tip_i[0])} {f(p_tip_i[1])} Z" fill="{PAINT["crescent"]}"/>')
# 9) «ЎТ» монограммаси ва пастки устун
x1, y1, x2, y2 = T_BAR
o(f'<rect x="{f(x1)}" y="{f(y1)}" width="{f(x2-x1)}" height="{f(y2-y1)}" fill="{PAINT["tbar"]}"/>')
x1, y1, x2, y2 = T_STEM
o(f'<rect x="{f(x1)}" y="{f(y1)}" width="{f(x2-x1)}" height="{f(y2-y1)}" fill="{PAINT["tbar"]}"/>')
def u_path():
    a, b = U_OUT, U_IN
    xr_o = 2*U_CX - a['xl']; xr_i = 2*U_CX - b['xl']
    po1 = a['yc'] + a['k1']*(a['yb']-a['yc']); po2x = U_CX - a['k2']*(U_CX - a['xl'])
    pi1 = b['yc'] + b['k1']*(b['yb']-b['yc']); pi2x = U_CX - b['k2']*(U_CX - b['xl'])
    return (f'M{f(a["xl"])} {f(U_TOP)} L{f(b["xl"])} {f(U_TOP)} L{f(b["xl"])} {f(b["yc"])} '
            f'C{f(b["xl"])} {f(pi1)} {f(pi2x)} {f(b["yb"])} {f(U_CX)} {f(b["yb"])} '
            f'C{f(2*U_CX-pi2x)} {f(b["yb"])} {f(xr_i)} {f(pi1)} {f(xr_i)} {f(b["yc"])} '
            f'L{f(xr_i)} {f(U_TOP)} L{f(xr_o)} {f(U_TOP)} L{f(xr_o)} {f(a["yc"])} '
            f'C{f(xr_o)} {f(po1)} {f(2*U_CX-po2x)} {f(a["yb"])} {f(U_CX)} {f(a["yb"])} '
            f'C{f(po2x)} {f(a["yb"])} {f(a["xl"])} {f(po1)} {f(a["xl"])} {f(a["yc"])} Z')
o(f'<path d="{u_path()}" fill="{PAINT["u"]}"/>')
x1, y1, x2, y2 = STEM
o(f'<rect x="{f(x1)}" y="{f(y1)}" width="{f(x2-x1)}" height="{f(y2-y1)}" fill="{PAINT["stem"]}"/>')
o('</svg>')
open(sys.argv[1], 'w', encoding='utf-8').write('\n'.join(out) + '\n')
