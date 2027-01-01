"""Build the offline parameter library from diag.zip using only the embedded JSON.

Usage: python3 tool/ecu_parameters.py /path/to/diag.zip
No HTML or CONSULT expressions are executed. Measurement logs are excluded.
"""
import argparse
import ast
import gzip
import json
import math
import re
from pathlib import Path
from zipfile import ZipFile

DEST = Path(__file__).resolve().parents[1] / "assets" / "ecu_params"
KEEP = (
    "name", "en", "field", "formula", "unit", "states", "profiles",
    "sid", "identifier", "request", "key", "category", "wire", "ref", "copies",
)
REFERENCE = ("name", "condition", "value", "unit", "variant", "indication", "description", "display_range")
# Several objects have a CONSULT unit binding incompatible with their
# physical quantity. Preserve the original metadata for inspection only.
UNCERTAIN_UNITS = {
    'HCM': {'PR2553', 'PR2583'},
    'Lithium_Battery_Control': {'PR4274','PR4275','PR4276','PR4279','PR4280','PR4281','PR4282','PR4715'},
}
LAYOUT = re.compile(r"D(\d+) · бит ([0-7]) · (\d+) бит · (A_UINT32|A_INT32|A_BYTEFIELD)( · BE)?")
REQUEST = re.compile(r"(?:21 [\dA-F]{2}|22 [\dA-F]{2} [\dA-F]{2})")

# A few common abbreviated display labels expanded for text search. Keep
# the source label and internal name verbatim in the expandable details.
LABELS = {
    "HCM": {
        "ET01562": "Главный контактор HV+",
        "ET01563": "Контроль контактора HV+",
        "ET01564": "Главный контактор HV−",
        "ET01565": "Контроль контактора HV−",
        "ET01566": "Контактор предзаряда",
        "ET01567": "Контроль контактора предзаряда",
        "ET01557": "Реле быстрой зарядки DC+",
        "ET01560": "Реле быстрой зарядки DC−",
        "PR2560": "Снижение изоляции при зарядке, максимум счётчика",
        "PR2567": "Суммарное время READY",
        "PR2568": "Быстрые зарядки DC",
        "PR2570": "Обычные зарядки AC",
        "PR2580": "Заряд тяговой батареи, SOC",
        "PR2581": "Напряжение тяговой батареи",
        "PR2584": "Сигнал датчика изоляции",
        "PR2589": "Серийный номер батареи",
    },
    "Lithium_Battery_Control": {
        "PR4136": "Ток тяговой батареи",
        "PR4137": "Напряжение АКБ 12 В",
        "PR4138": "Сигнал датчика изоляции",
        "PR4238": "Максимальное напряжение ячейки",
        "PR4239": "Минимальное напряжение ячейки",
        "ET00506": "Главный контактор HV+",
        "PR4279": "Внутреннее сопротивление батареи",
        "PR4280": "Коэффициент старения по сопротивлению",
        "PR4282": "Текущая полная ёмкость",
        "PR4715": "Диффузионное сопротивление",
    },
}


def affine(node):
    """Recognize only linear forms of one field. Return scale, offset."""
    if isinstance(node, ast.Name) and node.id == "x":
        return 1, 0
    if isinstance(node, ast.Constant) and type(node.value) in (float, int):
        return 0, node.value
    if isinstance(node, ast.UnaryOp) and isinstance(node.op, ast.USub):
        a, b = affine(node.operand)
        return -a, -b
    if isinstance(node, ast.BinOp):
        a, b = affine(node.left)
        c, d = affine(node.right)
        if isinstance(node.op, ast.Add):
            return a + c, b + d
        if isinstance(node.op, ast.Sub):
            return a - c, b - d
        if isinstance(node.op, ast.Mult) and not a * c:
            return a * d + b * c, b * d
        if isinstance(node.op, ast.Div) and not c and d:
            return a / d, b / d
    raise ValueError("unrecognized operator")


def decoder(family, p):
    """Emit a small tagged tuple. Skip ambiguous order, types and compound fields."""
    m = LAYOUT.fullmatch(p["wire"])
    field = p["field"]
    if not field or not m or not REQUEST.fullmatch(p["request"]):
        return None
    if p["request"].replace(" ", "") != p["sid"] + p["identifier"]:
        return None
    byte, bit, size = map(int, m.groups()[:3])
    kind, big = m.group(4, 5)
    expr = p["formula"].replace(field, "x").strip()
    if size < 1 or byte * 8 + bit + size > 4095 * 8:
        return None
    if kind == "A_BYTEFIELD":
        if bit or size % 8:
            return None
        if expr in ("$HexaToString$(x)", "x"):
            return [byte, bit, size, "hex"]
        text = re.fullmatch(r'(?:"([A-Za-z0-9._ -]{0,20})"\s*\+\s*)?\$HexaTo(Ascii|UTF8)\$\(\s*x\s*\)', expr)
        if text:
            return [byte, bit, size, text[2].lower(), text[1] or ""]
        return None
    # Fields crossing several bytes require explicit byte order and alignment.
    if size > 32 or bit + size > 8 and (not big or bit or size % 8):
        return None
    # The motor power scale provided by this profile conflicts with the ZE1
    # decoder elsewhere in LeafLink. Keep raw data and show the source formula.
    if family == "HCM" and p["request"] == "22 11 46":
        return None
    if len(expr) > 160 or expr.count("x") != 1 or not re.fullmatch(r"[\d.x +*/()-]+", expr):
        return None
    try:
        a, b = affine(ast.parse(expr, mode="eval").body)
    except (ValueError, SyntaxError, ArithmeticError):
        return None
    if not a or not all(math.isfinite(x) and abs(x) < 1e9 for x in (a, b)):
        return None
    return [byte, bit, size, "signed" if kind == "A_INT32" else "unsigned", a, b]


def extract(source):
    with ZipFile(source) as archive:
        raw = archive.read("ZE1_diagnostic_parameters.html").decode("utf-8-sig")
    match = re.search(r'<script type="application/json" id="book">(.*?)</script>', raw, re.S)
    if not match:
        raise ValueError("Missing embedded CONSULT data")
    return json.loads(match[1])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    book = extract(parser.parse_args().archive)
    DEST.mkdir(parents=True, exist_ok=True)
    total = supported = copies = profiles = 0
    for family in book["families"]:
        fid = family["id"]
        if not re.fullmatch(r"[a-zA-Z0-9_]+", fid):
            raise ValueError(fid)
        ids = {p["id"] for p in family["profiles"]}
        profiles += len(ids)
        refs = family["refs"]
        selected = {}
        rows = []
        for original in family["params"]:
            p = {k: original[k] for k in KEEP if original[k]}
            label = LABELS.get(fid, {}).get(p["key"])
            if label:
                p["label"] = label
            if not set(original["profiles"]).issubset(ids):
                raise ValueError("Profile mismatch")
            total += 1
            copies += original["copies"]
            if original["ref"]:
                for ix in original["ref"]:
                    r = refs[ix]
                    selected[str(ix)] = {k: r[k] for k in REFERENCE if r.get(k)}
            op = decoder(fid, original)
            if p["key"] in UNCERTAIN_UNITS.get(fid, ()):
                p["unverifiedUnit"] = p.pop("unit", "")
                op = None
            if op:
                supported += 1
                p["op"] = op
            if original["copies"] == 1:
                del p["copies"]
            rows.append(p)
        bundle = {"family": fid, "profiles": sorted(ids), "rows": rows, "references": selected}
        text = json.dumps(bundle, separators=(",", ":"), ensure_ascii=False)
        if re.search(r"(?:[a-zA-Z]:[\\/]|://|/Users/|/home/)", text):
            raise ValueError("Unexpected external reference in " + fid)
        (DEST / (fid + ".json.gz")).write_bytes(gzip.compress(text.encode(), mtime=0))
    if copies != book["summary"]["rows"] or profiles != book["summary"]["profiles"]:
        raise ValueError("Totals do not match")
    print(f"{profiles} profiles, {total} rows, {copies} bindings, {supported} decoders")


if __name__ == "__main__":
    main()
