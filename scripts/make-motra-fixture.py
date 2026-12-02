#!/usr/bin/env python3
"""Writes a small, made-up Motra export (.xlsx) for the importer tests, laid out like Motra's real "Export Data" file:
one sheet of workout blocks, text in sharedStrings.xml, numbers as numeric cells. No real person's data.

Usage: python3 scripts/make-motra-fixture.py OUT.xlsx [--base64]
With --base64 it prints the file as base64 (what MotraImporterTests embeds) instead of only writing it.
"""
import base64
import sys
import zipfile
from xml.sax.saxutils import escape

BLANK = "   "

# (title, start, end, sets); a set is (exercise, weight, reps, time, distance, rest, effort, muscles, note)
WORKOUTS = [
    ("Monday Evening Push, Heavy", "2026-01-05 18:00:00", "2026-01-05 19:10:00", [
        ("Barbell Bench Press", 60, 10, 31.877690076828003, 0, 0, "", "chest", ""),
        ("Barbell Bench Press", 80, 8, 25.5, 0, 150, "", "chest", "Paused, 1s"),
        ("Pull-Up", 10, 6, 20.1, 0, 120, "", "lats", ""),
        ("Pull-Up", 0, 8, 18.0, 0, 90, "", "lats", ""),
        ("Wall Sit", 0, 0, 45, 0, 60, "", "quads", ""),
        ("Kettlebell Farmer's Walk", 24, 0, 0, 30, 90, "", "forearms, traps", ""),
        ("Machine Ab Crunch", 40, 0, 0, 0, 0, "", "abs", ""),
    ]),
    ("Wednesday Afternoon Run", "2026-01-07 11:46:47", "2026-01-07 12:08:10", []),
    ("Friday Morning Legs", "2026-01-09 07:30:00", "2026-01-09 08:25:00", [
        ("Machine Pendulum Squat", 100, 10, 40.2, 0, 0, "", "quads, glutes", ""),
        ("Machine Pendulum Squat", 110, 8, 38.0, 0, 180, "", "quads, glutes", ""),
    ]),
]


def rows():
    out = []
    for title, start, end, sets in WORKOUTS:
        out.append([title])
        out.append(["Workout Start", start])
        out.append(["Workout End", end])
        out.append(["Total Duration (seconds)", 4200])
        out.append(["Total Sets", len(sets)])
        out.append(["Burned Calories", 300])
        out.append(["Total TVL (kgs)", 1234])
        out.append(["Effort", "N/A"])
        out.append([BLANK])
        out.append(["Heart Rate Zones"])
        out.append(["Zone 1", "Zone 2", "Zone 3", "Zone 4", "Zone 5"])
        out.append(["31m 28s", "4m 1s", "0s", "0s", "0s"])
        out.append([BLANK])
        if sets:
            out.append(["All Sets"])
            out.append(["Exercise", "Weight (kgs)", "Reps", "Time (seconds)", "Distance (m)", "Rest Time (seconds)",
                        "Effort", "Primary Muscle Groups", "Note"])
            out.extend(list(s) for s in sets)
        out.append([""])
    return out


def column(index):
    name = ""
    index += 1
    while index:
        index, rem = divmod(index - 1, 26)
        name = chr(65 + rem) + name
    return name


def build(path):
    strings, lookup = [], {}

    def shared(text):
        if text not in lookup:
            lookup[text] = len(strings)
            strings.append(text)
        return lookup[text]

    xml_rows = []
    for r, row in enumerate(rows(), start=1):
        cells = []
        for c, value in enumerate(row):
            ref = f"{column(c)}{r}"
            if isinstance(value, (int, float)):
                cells.append(f'<c r="{ref}"><v>{value}</v></c>')
            elif value == "N/A":
                # One inline string, as some writers emit them.
                cells.append(f'<c r="{ref}" t="inlineStr"><is><t>{escape(value)}</t></is></c>')
            else:
                cells.append(f'<c r="{ref}" t="s"><v>{shared(value)}</v></c>')
        xml_rows.append(f'<row r="{r}">' + "".join(cells) + "</row>")
    ns = 'xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"'
    rel_ns = 'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"'
    sheet = (f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<worksheet {ns} {rel_ns}>'
             f'<sheetData>{"".join(xml_rows)}</sheetData></worksheet>')
    sst = (f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<sst {ns} count="{len(strings)}" '
           f'uniqueCount="{len(strings)}">'
           + "".join(f'<si><t xml:space="preserve">{escape(s)}</t></si>' for s in strings) + "</sst>")
    workbook = (f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<workbook {ns} {rel_ns}><sheets>'
                '<sheet name="Workouts" sheetId="1" r:id="rId1"/></sheets></workbook>')
    rels = ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
            '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/'
            'worksheet" Target="worksheets/sheet1.xml"/>'
            '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/'
            'sharedStrings" Target="sharedStrings.xml"/></Relationships>')
    types = ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
             '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
             '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
             '<Default Extension="xml" ContentType="application/xml"/>'
             '<Override PartName="/xl/workbook.xml" '
             'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
             '<Override PartName="/xl/worksheets/sheet1.xml" '
             'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
             '<Override PartName="/xl/sharedStrings.xml" '
             'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml"/>'
             '</Types>')
    package_rels = ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
                    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
                    '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/'
                    'relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>')
    members = [("[Content_Types].xml", types, zipfile.ZIP_STORED),
               ("_rels/.rels", package_rels, zipfile.ZIP_STORED),
               ("xl/workbook.xml", workbook, zipfile.ZIP_DEFLATED),
               ("xl/_rels/workbook.xml.rels", rels, zipfile.ZIP_DEFLATED),
               ("xl/sharedStrings.xml", sst, zipfile.ZIP_DEFLATED),
               ("xl/worksheets/sheet1.xml", sheet, zipfile.ZIP_DEFLATED)]
    with zipfile.ZipFile(path, "w") as z:
        for name, text, method in members:
            # A fixed date keeps the file (and the base64 the tests embed) the same on every run.
            info = zipfile.ZipInfo(name, date_time=(2026, 1, 1, 0, 0, 0))
            info.compress_type = method
            z.writestr(info, text)


if __name__ == "__main__":
    out = sys.argv[1]
    build(out)
    if "--base64" in sys.argv:
        print(base64.b64encode(open(out, "rb").read()).decode())
