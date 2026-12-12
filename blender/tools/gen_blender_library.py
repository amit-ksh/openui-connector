#!/usr/bin/env python3
"""Derives openui_blender/libraries/openui-blender.library.json from the pinned upstream
react-ui spec (the same input as tools/gen_godot_library.py): a subset of components that
Blender's UILayout renders well, with identical upstream signatures. Metric and ProgressBar
are taken verbatim from the Godot library, so the three hosts share one vocabulary.

    python blender/tools/gen_blender_library.py
"""
import json
import pathlib
import re

REPO = pathlib.Path(__file__).resolve().parents[2]
UPSTREAM = REPO / "godot/addons/openui/libraries/upstream/openui-react-ui.spec.json"
GODOT_LIB = REPO / "godot/addons/openui/libraries/openui-godot.library.json"
OUT = REPO / "blender/openui_blender/libraries/openui-blender.library.json"

KEEP = """Stack Card CardHeader TextContent Callout Separator Table Col Form FormControl Label
Input TextArea Select SelectItem Slider CheckBoxGroup CheckBoxItem RadioGroup RadioItem SwitchGroup
SwitchItem Button Buttons Tabs TabItem Accordion AccordionItem Tag TagBlock BarChart LineChart
PieChart Series Steps StepsItem Icon""".split()
EXTRA = ["Metric", "ProgressBar"]  # same signatures as the Godot library

up = json.loads(UPSTREAM.read_text(encoding="utf-8"))
godot = json.loads(GODOT_LIB.read_text(encoding="utf-8"))
keep = set(KEEP) | set(EXTRA)


def trim_sig(sig):
    def union(m):
        return "(" + " | ".join(x for x in m.group(1).split(" | ") if x in keep) + ")[]"
    sig = re.sub(r"\(([A-Za-z]+(?: \| [A-Za-z]+)+)\)\[\]", union, sig)

    def fc(m):
        return "input: " + " | ".join(x for x in m.group(1).split(" | ") if x in keep) + ","
    return re.sub(r"input: ([A-Za-z]+(?: \| [A-Za-z]+)+),", fc, sig)


def trim_schema(n):
    if isinstance(n, list):
        out = [trim_schema(x) for x in n]
        return [x for x in out if not (isinstance(x, dict) and "$ref" in x and x["$ref"].rsplit("/", 1)[1] not in keep)]
    if isinstance(n, dict):
        return {k: trim_schema(v) for k, v in n.items()}
    return n


comps, defs, props = {}, {}, {}
for name in KEEP:
    c = up["components"][name]
    comps[name] = {**c, "signature": trim_sig(c["signature"])}
    defs[name] = trim_schema(up["schema"]["$defs"][name])
for name, d in up["schema"]["$defs"].items():  # shared data definitions (ActionExpression, ...)
    if name not in up["schema"]["properties"]:
        defs[name] = d
for name in EXTRA:
    comps[name] = godot["components"][name]
    defs[name] = godot["schema"]["$defs"][name]
for name in comps:
    props[name] = {"$ref": "#/$defs/" + name}
schema = {"$schema": up["schema"]["$schema"], "type": "object", "properties": props,
          "required": list(comps), "additionalProperties": False, "$defs": defs}

groups = [
    {"name": "Layout", "components": ["Stack", "Tabs", "TabItem", "Accordion", "AccordionItem", "Steps", "StepsItem", "Separator"], "notes": [
        "- Use Stack direction \"row\" for side-by-side content; the UI is shown in a narrow Blender side panel, so keep rows short.",
        "- Use Tabs for alternative views of the same data."]},
    {"name": "Content", "components": ["Card", "CardHeader", "TextContent", "Callout", "Tag", "TagBlock", "Metric", "ProgressBar", "Icon"], "notes": [
        "- Use Metric for headline numbers and ProgressBar for health, progress or quota values.",
        "- Icon names are lucide-style (\"check\", \"settings\", \"trash\", \"triangle-alert\", ...)."]},
    {"name": "Tables", "components": ["Table", "Col"], "notes": [
        "- Table is column-oriented: Table([Col(\"Name\", names), Col(\"Qty\", counts, \"number\")])."]},
    {"name": "Charts", "components": ["BarChart", "LineChart", "PieChart", "Series"], "notes": [
        "- Charts are drawn as labelled bars: BarChart/LineChart take labels plus Series(category, values); PieChart takes labels and values."]},
    {"name": "Forms", "components": ["Form", "FormControl", "Label", "Input", "TextArea", "Select", "SelectItem", "Slider",
        "CheckBoxGroup", "CheckBoxItem", "RadioGroup", "RadioItem", "SwitchGroup", "SwitchItem"], "notes": [
        "- Every field needs a unique name. Bind a field to a $variable with the trailing value argument to read it elsewhere.",
        "- Slider value is an array with one number, e.g. defaultValue [50]."]},
    {"name": "Buttons", "components": ["Button", "Buttons"], "notes": [
        "- Button action: Action([@Set($x, 1), @ToAssistant(\"msg\")]) or a mutation @Run(...)."]},
]
out = {"root": "Stack", "components": comps, "componentGroups": groups, "schema": schema}
OUT.parent.mkdir(parents=True, exist_ok=True)
with open(OUT, "w", encoding="utf-8", newline="\n") as f:
    f.write(json.dumps(out, indent=1, ensure_ascii=False) + "\n")
print(len(comps), "components")
