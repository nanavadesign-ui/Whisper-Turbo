"""Geometry helpers: all shapes are built from lines + cubic Beziers and merged with skia-pathops."""
import math
from pathops import Path, op, PathOp

K = 0.5522847498  # circle -> cubic Bezier constant


def _new():
    p = Path()
    return p, p.getPen()


def rrect(x, y, w, h, tl=0, tr=0, br=0, bl=0):
    """Rounded rectangle, per-corner radii (SVG coords, y down). Radius 0 = sharp."""
    p, pen = _new()
    pen.moveTo((x + tl, y))
    pen.lineTo((x + w - tr, y))
    if tr:
        pen.curveTo((x + w - tr + K * tr, y), (x + w, y + tr - K * tr), (x + w, y + tr))
    pen.lineTo((x + w, y + h - br))
    if br:
        pen.curveTo((x + w, y + h - br + K * br), (x + w - br + K * br, y + h), (x + w - br, y + h))
    pen.lineTo((x + bl, y + h))
    if bl:
        pen.curveTo((x + bl - K * bl, y + h), (x, y + h - bl + K * bl), (x, y + h - bl))
    pen.lineTo((x, y + tl))
    if tl:
        pen.curveTo((x, y + tl - K * tl), (x + tl - K * tl, y), (x + tl, y))
    pen.closePath()
    return p


def circle(cx, cy, r):
    p, pen = _new()
    pen.moveTo((cx + r, cy))
    pen.curveTo((cx + r, cy + K * r), (cx + K * r, cy + r), (cx, cy + r))
    pen.curveTo((cx - K * r, cy + r), (cx - r, cy + K * r), (cx - r, cy))
    pen.curveTo((cx - r, cy - K * r), (cx - K * r, cy - r), (cx, cy - r))
    pen.curveTo((cx + K * r, cy - r), (cx + r, cy - K * r), (cx + r, cy))
    pen.closePath()
    return p


def stadium(p1, p2, w):
    """Line segment p1-p2 with round caps and stroke width w, as a closed outline."""
    (x1, y1), (x2, y2) = p1, p2
    r = w / 2.0
    dx, dy = x2 - x1, y2 - y1
    L = math.hypot(dx, dy)
    ux, uy = dx / L, dy / L          # along
    nx, ny = -uy, ux                 # normal
    p, pen = _new()

    def cap(cx, cy, ax, ay, bx, by, tx, ty):
        # half circle from A-side to B-side bulging toward (tx,ty)
        # two quarter arcs through the tip
        mx, my = cx + tx * r, cy + ty * r
        pen.curveTo((cx + ax * r + tx * r * K, cy + ay * r + ty * r * K),
                    (mx + ax * r * K, my + ay * r * K), (mx, my))
        pen.curveTo((mx + bx * r * K, my + by * r * K),
                    (cx + bx * r + tx * r * K, cy + by * r + ty * r * K),
                    (cx + bx * r, cy + by * r))

    # start on p1 at +normal side
    pen.moveTo((x1 + nx * r, y1 + ny * r))
    pen.lineTo((x2 + nx * r, y2 + ny * r))
    # cap at p2 : from +n to -n, bulging along +u
    cap(x2, y2, nx, ny, -nx, -ny, ux, uy)
    pen.lineTo((x1 - nx * r, y1 - ny * r))
    # cap at p1 : from -n to +n, bulging along -u
    cap(x1, y1, -nx, -ny, nx, ny, -ux, -uy)
    pen.closePath()
    return p


def union(*paths):
    out = paths[0]
    for q in paths[1:]:
        out = op(out, q, PathOp.UNION, fix_winding=True)
    return out


def intersect(a, b):
    return op(a, b, PathOp.INTERSECTION, fix_winding=True)


def diff(a, b):
    return op(a, b, PathOp.DIFFERENCE, fix_winding=True)


def _f(v, nd):
    s = f"{v:.{nd}f}".rstrip("0").rstrip(".")
    return "0" if s in ("-0", "") else s


def to_d(path, a=1.0, d=1.0, e=0.0, f=0.0, nd=1):
    """Path -> SVG 'd' string with affine x'=a*x+e, y'=d*y+f (no skew), rounded to nd decimals."""
    out = []
    for verb, pts in path.segments:
        tp = [(_f(a * x + e, nd), _f(d * y + f, nd)) for (x, y) in pts]
        if verb == "moveTo":
            out.append("M" + " ".join(f"{x} {y}" for x, y in tp))
        elif verb == "lineTo":
            out.append("L" + " ".join(f"{x} {y}" for x, y in tp))
        elif verb == "curveTo":
            out.append("C" + " ".join(f"{x} {y}" for x, y in tp))
        elif verb == "qCurveTo":
            out.append("Q" + " ".join(f"{x} {y}" for x, y in tp))
        elif verb == "closePath":
            out.append("Z")
        elif verb == "endPath":
            pass
    return "".join(out)


def bounds(path):
    return path.bounds  # (xmin, ymin, xmax, ymax)
