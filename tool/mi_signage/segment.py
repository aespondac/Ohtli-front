"""Recorta los mosaicos (identificador de línea + pictogramas) de una página del manual MI.
Uso: segment.py pagina.png salida_dir  → imprime filas y columnas encontradas."""
import sys, os, json
import numpy as np
from PIL import Image

def runs(mask):
    """Tramos [ini, fin) donde mask es True."""
    out=[]; start=None
    for i,v in enumerate(mask):
        if v and start is None: start=i
        if not v and start is not None: out.append((start,i)); start=None
    if start is not None: out.append((start,len(mask)))
    return out

def segment(path, min_gap=3):
    im=Image.open(path).convert('RGBA'); a=np.array(im)
    alpha=a[:,:,3]>40
    rows=runs(alpha.any(axis=1))
    result=[]
    for (y0,y1) in rows:
        h=y1-y0
        band=alpha[y0:y1]
        cols=runs(band.any(axis=0))
        # junta huecos menores a min_gap (antialias dentro de un pictograma)
        merged=[]
        for c in cols:
            if merged and c[0]-merged[-1][1] < min_gap: merged[-1]=(merged[-1][0],c[1])
            else: merged.append(c)
        tiles=[]
        for (x0,x1) in merged:
            sub=band[:,x0:x1]
            ys=runs(sub.any(axis=1))
            ty0,ty1=ys[0][0],ys[-1][1]
            tiles.append((x0,y0+ty0,x1,y0+ty1))
        result.append(((y0,y1),tiles))
    return im,result

if __name__=='__main__':
    im,res=segment(sys.argv[1])
    for (y0,y1),tiles in res:
        ws=[t[2]-t[0] for t in tiles]
        print(f'fila y={y0}-{y1} h={y1-y0} n={len(tiles)} anchos={sorted(set(ws))[:6]}')
