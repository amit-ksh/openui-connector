## Golden test for OUIPromptBuilder against output of lang-core's generateSystemPrompt.
##
##   godot --headless --path godot --script res://tests/prompt_runner.gd
##
## Cases: tests/golden/*.case.json ({library, promptOptions}) with matching *.txt,
## plus prompt_library.txt (the official fixture library, default options).
## Goldens are produced by tools-side Node script (see docs), never at runtime.
extends SceneTree


func _init() -> void:
	var golden := ProjectSettings.globalize_path("res://tests/golden")
	var fixtures := ProjectSettings.globalize_path("res://").path_join("../spec-fixtures/1.0").simplify_path()
	var cases: Array = []  # [name, library, options, golden_file]

	var lib_text := FileAccess.get_file_as_string(fixtures.path_join("library.json"))
	cases.append(["library", JSON.parse_string(lib_text), {}, golden.path_join("prompt_library.txt")])
	var up_text := FileAccess.get_file_as_string("res://addons/openui/libraries/upstream/openui-react-ui.spec.json")
	cases.append(["react_ui", JSON.parse_string(up_text), {}, golden.path_join("prompt_react_ui.txt")])
	for f in DirAccess.get_files_at(golden):
		if f.ends_with(".case.json"):
			var base := f.trim_suffix(".case.json")
			var c: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(golden.path_join(f)))
			cases.append([base, c["library"], c.get("promptOptions", {}), golden.path_join(base + ".txt")])

	var passed := 0
	for c in cases:
		var want := FileAccess.get_file_as_string(c[3])
		var got := OUIPromptBuilder.generate(c[1], c[2])
		if got == want:
			passed += 1
		else:
			print("FAIL ", c[0], ": ", _first_diff(got, want))
	print("prompt %d/%d" % [passed, cases.size()])
	quit(0 if passed == cases.size() else 1)


func _first_diff(got: String, want: String) -> String:
	var n := mini(got.length(), want.length())
	for i in n:
		if got[i] != want[i]:
			var from := maxi(0, i - 40)
			return "at %d: got %s / want %s" % [i, JSON.stringify(got.substr(from, 80)), JSON.stringify(want.substr(from, 80))]
	return "length differs (got %d, want %d)" % [got.length(), want.length()]
