## Table(columns: Col[]) as a GridContainer: a header row, then one row per data item.
## Cells hold text or whole components (a Button in a "Buy" column works).
class_name OUITableComponents
extends RefCounted


class Table:
	extends OUIComponent

	func create(_ctx: OUIRenderCtx, _node: Dictionary) -> Control:
		var g := GridContainer.new()
		g.add_theme_constant_override("h_separation", 16)
		return g

	func update(control: Control, node: Dictionary, ctx: OUIRenderCtx) -> void:
		var cols: Array = []
		for c in OUIRenderCtx.list(node["props"].get("columns")):
			if OUIAst.is_element(c):
				cols.append(c["props"])
		var grid := control as GridContainer
		grid.columns = maxi(cols.size(), 1)
		var rows := 0
		for c in cols:
			rows = maxi(rows, OUIRenderCtx.list(c.get("data")).size())
		var specs: Array = []
		for ci in cols.size():
			specs.append(ctx.text_spec("h%d" % ci, OUIRenderCtx.text(cols[ci].get("label")), "OUITableHeader", _align(cols[ci])))
		for r in rows:
			for ci in cols.size():
				var data := OUIRenderCtx.list(cols[ci].get("data"))
				var cell: Variant = data[r] if r < data.size() else null
				var spec := _cell_spec(ctx, cell, "r%d_c%d" % [r, ci], cols[ci])
				if spec.is_empty():
					spec = ctx.text_spec("r%d_c%d" % [r, ci], "")
				specs.append(spec)
		ctx.sync_specs(grid, specs, "cells", ctx.form_of(control))

	func _align(col: Dictionary) -> int:
		return HORIZONTAL_ALIGNMENT_RIGHT if col.get("type") == "number" else HORIZONTAL_ALIGNMENT_LEFT

	func _cell_spec(ctx: OUIRenderCtx, cell: Variant, key: String, col: Dictionary) -> Dictionary:
		if OUIAst.is_element(cell) and ctx.components.has(cell["typeName"]):
			return {"key": "e:" + key, "comp": ctx.components[cell["typeName"]], "node": cell}
		return ctx.text_spec(key, OUIRenderCtx.text(cell), "", _align(col))
