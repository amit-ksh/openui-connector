#!/usr/bin/env python3
"""Derives powershell/OpenUI/libraries/openui-wpf.library.json.

The WPF renderer implements the same component set as the Godot one, with identical
upstream signatures, so the component table and schema are derived from the pinned upstream
react-ui spec exactly the way tools/gen_godot_library.py does it (same KEEP list, same
Metric and ProgressBar extras, same union trimming). Only the prompt notes differ: they
describe WPF behaviour (local image files, tool-driven data, PowerShell context).

Run: python powershell/tools/gen_wpf_library.py
"""
import importlib.util
import io
import json
import pathlib
import contextlib

repo = pathlib.Path(__file__).resolve().parent.parent.parent
godot_gen = repo / "tools" / "gen_godot_library.py"
godot_out = repo / "godot/addons/openui/libraries/openui-godot.library.json"

# Reuse the Godot generator's logic: run it for its side-effect free pieces by executing it
# against a scratch copy of its output path, then read the library it produced.
src = godot_gen.read_text(encoding="utf-8")
before = godot_out.read_bytes() if godot_out.exists() else None
spec = importlib.util.spec_from_loader("gen_godot_library", loader=None)
mod = importlib.util.module_from_spec(spec)
mod.__file__ = str(godot_gen)
with contextlib.redirect_stdout(io.StringIO()):
    exec(compile(src, str(godot_gen), "exec"), mod.__dict__)
# The Godot script rewrites its own output; restore it byte-for-byte (this tool must not touch godot/).
if before is not None:
    godot_out.write_bytes(before)
base = mod.out

groups = [
    {"name": "Layout", "components": ["Stack", "Tabs", "TabItem", "Accordion", "AccordionItem", "Steps", "StepsItem", "Carousel", "Modal", "Separator"], "notes": [
        "- Use Stack direction \"row\" for side-by-side content; wrap=true gives a flowing grid.",
        "- Use Tabs for alternative views of the same data; the selected tab is kept while the UI updates.",
        "- Modal open is a $boolean binding: a Button with Action([@Set($open, true)]) opens it (a small window); Buttons inside reset it."]},
    {"name": "Content", "components": ["Card", "CardHeader", "TextContent", "Callout", "Image", "Tag", "TagBlock", "Metric", "ProgressBar", "Icon", "ImageGallery", "CodeBlock", "MarkDownRenderer"], "notes": [
        "- Image src must be an absolute local file path (png, jpg, gif, bmp, ico); URLs are not loaded and show the alt text.",
        "- Use Metric for headline numbers and ProgressBar for completion or load values.",
        "- MarkDownRenderer supports headings, lists, bold, italic, inline code and links; everything else is shown as plain text."]},
    {"name": "Tables", "components": ["Table", "Col"], "notes": [
        "- Table is column-oriented: Table([Col(\"Name\", names), Col(\"Qty\", counts, \"number\")]). With a Query, pluck columns: Col(\"Name\", data.rows.name).",
        "- A Col may hold components (for example Buttons) instead of text."]},
    {"name": "Charts", "components": ["BarChart", "LineChart", "AreaChart", "HorizontalBarChart", "RadarChart", "PieChart", "Series"], "notes": [
        "- BarChart/LineChart take labels plus Series(category, values); PieChart takes labels and values."]},
    {"name": "Forms", "components": ["Form", "FormControl", "Label", "Input", "TextArea", "Select", "SelectItem", "Slider",
        "CheckBoxGroup", "CheckBoxItem", "RadioGroup", "RadioItem", "SwitchGroup", "SwitchItem", "DatePicker"], "notes": [
        "- Every field needs a unique name. Bind a field to a $variable with the trailing value argument to read it elsewhere.",
        "- Slider value is an array with one number, e.g. defaultValue [50].",
        "- DatePicker stores ISO dates (YYYY-MM-DD); range mode stores {from, to}."]},
    {"name": "Buttons", "components": ["Button", "Buttons", "IconButton"], "notes": [
        "- Button action: Action([@Set($x, 1), @ToAssistant(\"msg\")]) or a mutation @Run(...). A Mutation that changes the machine asks the user to confirm first."]},
]
out = {"root": "Stack", "components": base["components"], "componentGroups": groups, "schema": base["schema"]}
dest = pathlib.Path(__file__).resolve().parent.parent / "OpenUI" / "libraries" / "openui-wpf.library.json"
dest.parent.mkdir(parents=True, exist_ok=True)
with open(dest, "w", encoding="utf-8", newline="\n") as f:
    f.write(json.dumps(out, indent=1, ensure_ascii=False) + "\n")
print(len(out["components"]), "components ->", dest)
