#!/usr/bin/env python3
"""Derives libraries/openui-godot.library.json from the pinned upstream
react-ui spec: keeps a subset of components with identical signatures, trims
union members to the kept set and adds the Godot-native extras.
Run: python tools/gen_godot_library.py"""
import json, re, pathlib

root = pathlib.Path(__file__).resolve().parent.parent / "godot/addons/openui/libraries"
up = json.loads((root / "upstream/openui-react-ui.spec.json").read_text(encoding="utf-8"))

KEEP = """Stack Card CardHeader TextContent Callout Separator Image Table Col Form FormControl Label
Input TextArea Select SelectItem Slider CheckBoxGroup CheckBoxItem RadioGroup RadioItem SwitchGroup
SwitchItem Button Buttons Tabs TabItem Accordion AccordionItem Tag TagBlock BarChart LineChart
PieChart Series Steps StepsItem Carousel Modal DatePicker Icon IconButton AreaChart HorizontalBarChart
RadarChart ImageGallery CodeBlock MarkDownRenderer""".split()
EXTRA = {
    "Metric": ("Metric(label: string, value: string, delta?: string, variant?: \"neutral\" | \"success\" | \"warning\" | \"danger\")",
        "Big number with a caption, e.g. a KPI or a game stat. delta is a short change note such as \"+4%\".",
        {"label": {"type": "string"}, "value": {"type": "string"}, "delta": {"type": "string"},
         "variant": {"type": "string", "enum": ["neutral", "success", "warning", "danger"]}}, ["label", "value"]),
    "ProgressBar": ("ProgressBar(value: number, max?: number, label?: string)",
        "Horizontal progress bar. max defaults to 100.",
        {"value": {"type": "number"}, "max": {"type": "number"}, "label": {"type": "string"}}, ["value"]),
}
keep = set(KEEP) | set(EXTRA)

def trim_sig(sig):
    def union(m):
        members = [x for x in m.group(1).split(" | ") if x in keep]
        return "(" + " | ".join(members) + ")[]"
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
# Shared data definitions (ActionExpression, ...) are inlined by OUILibrary.
for name, d in up["schema"]["$defs"].items():
    if name not in up["schema"]["properties"]:
        defs[name] = d
for name, (sig, desc, p, req) in EXTRA.items():
    comps[name] = {"signature": sig, "description": desc}
    defs[name] = {"type": "object", "properties": p, "required": req, "additionalProperties": False, "description": desc}
for name in comps:
    props[name] = {"$ref": "#/$defs/" + name}
schema = {"$schema": up["schema"]["$schema"], "type": "object", "properties": props,
          "required": list(comps), "additionalProperties": False, "$defs": defs}

groups = [
    {"name": "Layout", "components": ["Stack", "Tabs", "TabItem", "Accordion", "AccordionItem", "Steps", "StepsItem", "Carousel", "Modal", "Separator"], "notes": [
        "- Use Stack direction \"row\" for side-by-side content; wrap=true gives a flowing grid.",
        "- Use Tabs for alternative views of the same data.",
        "- Modal open is a $boolean binding: a Button with Action([@Set($open, true)]) opens it; the close button resets it."]},
    {"name": "Content", "components": ["Card", "CardHeader", "TextContent", "Callout", "Image", "Tag", "TagBlock", "Metric", "ProgressBar", "Icon", "ImageGallery", "CodeBlock", "MarkDownRenderer"], "notes": [
        "- Image src must be a res:// path of the game; other URLs are not loaded.",
        "- Use Metric for headline numbers and ProgressBar for health, XP or loading values."]},
    {"name": "Tables", "components": ["Table", "Col"], "notes": [
        "- Table is column-oriented: Table([Col(\"Name\", names), Col(\"Qty\", counts, \"number\")])."]},
    {"name": "Charts", "components": ["BarChart", "LineChart", "AreaChart", "HorizontalBarChart", "RadarChart", "PieChart", "Series"], "notes": [
        "- BarChart/LineChart take labels plus Series(category, values); PieChart takes labels and values."]},
    {"name": "Forms", "components": ["Form", "FormControl", "Label", "Input", "TextArea", "Select", "SelectItem", "Slider",
        "CheckBoxGroup", "CheckBoxItem", "RadioGroup", "RadioItem", "SwitchGroup", "SwitchItem", "DatePicker"], "notes": [
        "- Every field needs a unique name. Bind a field to a $variable with the trailing value argument to read it elsewhere.",
        "- Slider value is an array with one number, e.g. defaultValue [50]."]},
    {"name": "Buttons", "components": ["Button", "Buttons", "IconButton"], "notes": [
        "- Button action: Action([@Set($x, 1), @ToAssistant(\"msg\")]) or a mutation @Run(...)."]},
]
out = {"root": "Stack", "components": comps, "componentGroups": groups, "schema": schema}
with open(root / "openui-godot.library.json", "w", encoding="utf-8", newline="\n") as f:
    f.write(json.dumps(out, indent=1, ensure_ascii=False) + "\n")
print(len(comps), "components")
