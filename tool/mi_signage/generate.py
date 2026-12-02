"""Genera los assets oficiales de Movilidad Integrada (MI) para «Cómo llegar».

Fuente: «Manual de integración gráfica y visual para el sistema integrado de transporte»
(SEMOVI, 2024), páginas de integración iconográfica e iconografía de cada sistema, y el GTFS
abierto de la CDMX para el nombre de cada estación en el orden de la línea.

Uso (desde la raíz del front; necesita poppler —pdftocairo— y Pillow):
    python3 tool/mi_signage/generate.py ~/ohtli-work/mi-oficial
El directorio de trabajo guarda el PDF, los renders y el GTFS (se descargan si faltan).

Produce:
    assets/mi/sistemas/<sistema>.png       logotipo de cada organismo en su silueta MI
    assets/mi/lineas/<sistema>_<línea>.png identificador oficial de línea
    assets/mi/estaciones/<sistema>_<línea>_<estación>.png  pictograma de estación
    lib/services/mi_signage_data.dart      índice de lo anterior

Las filas del manual no siempre van en el sentido del GTFS: cada sentido se revisó a ojo con
pictogramas conocidos (terminales y transbordos). Metrobús no lleva pictogramas de estación:
el GTFS no trae el recorrido completo de varias líneas y no se pudieron casar con certeza.
"""
import os, sys, json, csv, re, subprocess, unicodedata, urllib.request, zipfile, io, collections
import numpy as np
from PIL import Image
sys.path.insert(0, os.path.dirname(__file__))
from segment import segment, runs

WORK = os.path.expanduser(sys.argv[1] if len(sys.argv) > 1 else '~/ohtli-work/mi-oficial')
FRONT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
MANUAL_URL = 'https://www.semovi.cdmx.gob.mx/storage/app/media/Manuales/2024/Manual%20MI%202024.pdf'
GTFS_URL = ('https://datos.cdmx.gob.mx/dataset/75538d96-3ade-4bc5-ae7d-d85595e4522d/resource/'
            '32ed1b6b-41cd-49b3-b7f0-b57acb0eb819/download/gtfs.zip')
PX = 96  # 32 px lógicos a 3x

def fetch(url, path):
    if not os.path.exists(path):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        urllib.request.urlretrieve(url, path)
    return path

PDF = fetch(MANUAL_URL, f'{WORK}/pdf/manual-mi-2024.pdf')
if not os.path.exists(f'{WORK}/gtfs/stops.txt'):
    zipfile.ZipFile(fetch(GTFS_URL, f'{WORK}/gtfs/gtfs.zip')).extractall(f'{WORK}/gtfs')

def page(p, dpi):
    out = f'{WORK}/pdf/pg/r{dpi}_{p}'
    if not os.path.exists(out + '.png'):
        os.makedirs(os.path.dirname(out), exist_ok=True)
        subprocess.run(['pdftocairo', '-png', '-transp', '-r', str(dpi), '-singlefile', '-f', str(p), '-l', str(p), PDF, out], check=True)
    return out + '.png'

def norm(s):
    s = unicodedata.normalize('NFD', s.lower())
    s = ''.join(c for c in s if unicodedata.category(c) != 'Mn')
    s = re.sub(r'[^a-z0-9]+', ' ', s)
    return ' '.join(w for w in s.split() if w != 'y')

def slug(s): return norm(s).replace(' ', '-')

def save(img, path):
    s = max(img.size)
    sq = Image.new('RGBA', (s, s), (0, 0, 0, 0))
    sq.paste(img, ((s - img.width) // 2, (s - img.height) // 2))
    sq = sq.resize((PX, PX), Image.LANCZOS)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    sq.quantize(colors=48, method=Image.Quantize.FASTOCTREE).save(path, optimize=True)

def tile_rows(path):
    im, res = segment(path)
    rows = [t for (y0, y1), t in res if t and (t[0][2] - t[0][0]) > 100]
    crop = lambda t: im.crop(t)  # save() lo centra en un cuadro
    return [[crop(t) for t in r] for r in rows]

# --- GTFS: estaciones de cada línea en orden -------------------------------------------------
G = f'{WORK}/gtfs'
rd = lambda f: list(csv.DictReader(open(f'{G}/{f}', encoding='utf-8-sig')))
routes = {r['route_id']: r for r in rd('routes.txt')}
stops = {s['stop_id']: s['stop_name'] for s in rd('stops.txt')}
st = collections.defaultdict(list)
for r in csv.DictReader(open(f'{G}/stop_times.txt', encoding='utf-8-sig')):
    st[r['trip_id']].append((int(r['stop_sequence']), r['stop_id']))
seqs = {}
for t in rd('trips.txt'):
    r = routes[t['route_id']]
    key = f"{r['agency_id']}|{r['route_short_name']}|{int(float(t.get('direction_id') or 0))}"
    seq = [stops[s] for _, s in sorted(st[t['trip_id']])]
    if len(seq) > len(seqs.get(key, [])): seqs[key] = seq

def gtfs(key, reverse=False):
    s = seqs[key]
    return s[::-1] if reverse else s

# --- Logotipos de sistema ---------------------------------------------------------------------
A = f'{FRONT}/assets/mi'
for p, name in [(170, 'metro'), (243, 'metrobus'), (302, 'cablebus'), (345, 'ste'), (423, 'rtp'), (452, 'ruta')]:
    im = Image.open(page(p, 600)).convert('RGBA'); a = np.array(im).astype(int)
    sat = (a[:, :, :3].max(axis=2) - a[:, :, :3].min(axis=2) > 60) & (a[:, :, 3] > 200)
    rr = [r for r in runs(sat.any(axis=1)) if r[1] - r[0] > 100][0]
    x0, x1 = max(runs(sat[rr[0]:rr[1]].any(axis=0)), key=lambda c: c[1] - c[0])
    y0, y1 = [r for r in runs(sat[:, x0:x1].any(axis=1)) if r[1] - r[0] > 100][0]
    save(im.crop((x0, y0, x1, y1)), f'{A}/sistemas/{name}.png')

# --- Identificadores de línea y pictogramas ---------------------------------------------------
line_tiles, stations = [], {}  # línea → [(nombre, archivo)]

def add_line(system, line, tiles, names):
    key = f'{system}_{line}'
    save(tiles[0], f'{A}/lineas/{key}.png'); line_tiles.append(key)
    if names is None: return
    icons = tiles[1:]
    assert len(icons) == len(names), (key, len(icons), len(names))
    for img, name in zip(icons, names):
        if slug(name) not in {sl for _, sl in stations.get(key, [])}:
            save(img, f'{A}/estaciones/{key}_{slug(name)}.png')
        stations.setdefault(key, []).append((name, slug(name)))

def index(entries):
    """Nombre completo → archivo; luego cada parte ("Garibaldi y Lagunilla" → "lagunilla") si
    no es el nombre completo de otra estación de la línea."""
    idx = {norm(name): sl for name, sl in entries}
    for name, sl in entries:
        for part in re.split(r'/| y ', name):
            if len(norm(part)) >= 4: idx.setdefault(norm(part), sl)
    return idx

# Metro (pág. 204). Sentido de cada fila revisado a ojo: 2, 3, 4 y 9 van al revés del GTFS.
metro = tile_rows(page(204, 900))
metro = [r for r in metro if len(r) > 5]
for row, (ln, gl, rev) in zip(metro, [('1', '1', 0), ('2', '2', 1), ('3', '3', 1), ('4', '4', 1), ('5', '5', 0), ('6', '6', 0),
                                      ('7', '7', 0), ('8', '8', 0), ('9', '9', 1), ('A', 'A', 0), ('B', 'B', 0), ('12', 'L12', 0)]):
    add_line('metro', ln, row, gtfs(f'METRO|{gl}|0', rev))

# Metrobús (pág. 262): solo identificadores de línea.
for row, ln in zip([r for r in tile_rows(page(262, 900)) if len(r) > 5], '1234567'):
    add_line('metrobus', ln, row, None)

# Cablebús (pág. 313). La L1 tiene un ramal (Tlalpexco) que cuelga de Campos Revolución.
cbb = tile_rows(page(313, 900))
big = [r for r in cbb if r[0].width > 500]
l1, tlalpexco, l2, l3 = big[0], big[1], big[2], big[3]
add_line('cablebus', '1', l1 + tlalpexco, ['Indios Verdes', 'Santa María Ticomán', 'La Pastora', 'Campos Revolución', 'Cuautepec', 'Tlalpexco'])
add_line('cablebus', '2', l2, ['Constitución de 1917', 'Quetzalcóatl', 'Las Torres', 'Xalpa', 'Lomas de la Estancia', 'San Miguel Teotongo', 'Santa Marta'])
add_line('cablebus', '3', l3, gtfs('CBB|3|0', True))

# STE (pág. 356): Tren Ligero, Trolebús 9 (solo identificador), 10 y 12 (una fila por sentido).
ste = [r for r in tile_rows(page(356, 900)) if len(r) > 5]
add_line('tren_ligero', '1', ste[0], gtfs('TL|1|1'))
add_line('trolebus', '9', ste[1], None)
add_line('trolebus', '10', ste[3], gtfs('TROLE|10|0'))
add_line('trolebus', '12', ste[4], gtfs('TROLE|12|1'))
add_line('trolebus', '12', ste[5], gtfs('TROLE|12|0'))

# Nombres con que otras fuentes (Google) llaman a algunas estaciones.
EXTRA = {'cablebus_1': {'ticoman': 'santa-maria-ticoman'}}

# --- Índice en Dart ---------------------------------------------------------------------------
def dq(s): return "'" + s.replace("'", "\\'") + "'"
lines = ['// GENERADO por tool/mi_signage/generate.py: no editar a mano.',
         '// Pictogramas e identificadores del Manual de integración gráfica y visual MI (SEMOVI, 2024).',
         '',
         '/// Identificadores oficiales de línea: `assets/mi/lineas/<clave>.png`',
         'const Set<String> kMiLineTiles = {' + ', '.join(dq(k) for k in sorted(set(line_tiles))) + '};',
         '',
         '/// Pictogramas de estación por línea: nombre normalizado (o una parte) → archivo',
         '/// `assets/mi/estaciones/<línea>_<archivo>.png`',
         'const Map<String, Map<String, String>> kMiStationIcons = {']
for key in sorted(stations):
    lines.append(f'  {dq(key)}: {{')
    idx = index(stations[key])
    for al, sl in EXTRA.get(key, {}).items(): idx.setdefault(al, sl)
    for al, sl in sorted(idx.items()):
        lines.append(f'    {dq(al)}: {dq(sl)},')
    lines.append('  },')
lines.append('};')
open(f'{FRONT}/lib/services/mi_signage_data.dart', 'w').write('\n'.join(lines) + '\n')
n = sum(len({sl for _, sl in v}) for v in stations.values())
print(f'{len(set(line_tiles))} identificadores, {n} pictogramas de estación')
