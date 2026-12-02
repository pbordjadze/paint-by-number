"""Shared by the scripts here: where pbn is, OKLab of a paint's hex, and a template's numbers.
PBN (environment) names the pbn to run; by default the repository's release build
(`tools/swift.sh build -c release --static-swift-stdlib`)."""
import json, math, os, re, subprocess

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
PBN = os.environ.get('PBN', os.path.join(ROOT, '.build', 'release', 'pbn'))


def run(*args):
    """Runs pbn, failing loudly."""
    r = subprocess.run([PBN, *map(str, args)], capture_output=True, text=True)
    if r.returncode != 0:
        raise SystemExit(f'pbn {" ".join(map(str, args))} failed:\n{r.stderr[-2000:]}')
    return r.stdout


def oklab(h):
    """OKLab of an sRGB hex (RRGGBB), as `pbn names` prints a paint."""
    def lin(c):
        c /= 255
        return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4
    r, g, b = (lin(int(h[i:i + 2], 16)) for i in (0, 2, 4))
    l = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b
    m = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b
    s = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b
    l, m, s = (math.copysign(abs(v) ** (1 / 3), v) for v in (l, m, s))
    return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s, 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)


def paints(template):
    """The template's paints in number order, OKLab (via `pbn names`)."""
    return [oklab(h) for h in re.findall(r'#([0-9A-F]{6})', run('names', template))]


def numbers(template, out):
    """stats.json of the template (laid with no edits by `pbn edit`) and its numbers' font sizes,
    canvas units, from the SVG pbn writes beside it."""
    os.makedirs(out, exist_ok=True)
    empty = os.path.join(out, 'empty.json')
    with open(empty, 'w') as f:
        f.write('[]')
    run('edit', template, empty, '--out', out)
    stats = json.load(open(os.path.join(out, 'stats.json')))
    svg = open(os.path.join(out, 'template.svg')).read()
    return stats, [float(v) for v in re.findall(r'font-size="([\d.]+)"', svg)]


def photo(work):
    """make_photo.py's picture in `work`, made once."""
    path = os.path.join(work, 'painting.ppm')
    if not os.path.exists(path):
        subprocess.run(['python3', os.path.join(os.path.dirname(__file__), 'make_photo.py'), path], check=True)
    return path
