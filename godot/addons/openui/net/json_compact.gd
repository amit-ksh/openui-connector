## Compact JSON text like JavaScript's JSON.stringify: no spaces, and whole
## numbers print without ".0" (GDScript parses every JSON number as float).
class_name OUIJsonCompact
extends RefCounted


static func stringify(v: Variant) -> String:
	match typeof(v):
		TYPE_NIL:
			return "null"
		TYPE_BOOL:
			return "true" if v else "false"
		TYPE_INT, TYPE_FLOAT:
			# JSON.stringify: NaN and ±Infinity become null; otherwise Number::toString.
			var f := float(v)
			if is_nan(f) or is_inf(f):
				return "null"
			return OUIEcma.number_to_string(f)
		TYPE_STRING, TYPE_STRING_NAME:
			return JSON.stringify(String(v))
		TYPE_ARRAY:
			var items: Array[String] = []
			for x in v:
				items.append(stringify(x))
			return "[%s]" % ",".join(items)
		TYPE_DICTIONARY:
			var items: Array[String] = []
			for k in v:
				items.append("%s:%s" % [JSON.stringify(String(k)), stringify(v[k])])
			return "{%s}" % ",".join(items)
	return "null"
