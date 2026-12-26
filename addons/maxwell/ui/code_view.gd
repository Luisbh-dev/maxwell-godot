@tool
extends RefCounted
## Turns code into BBCode: GDScript syntax highlighting in the editor's own
## colors, and line diffs with added and removed lines tinted.

const KEYWORDS := ["and", "as", "assert", "await", "breakpoint", "class", "class_name", "const", "enum", "extends", "func", "in", "is", "namespace", "not", "or", "preload", "self", "signal", "static", "super", "trait", "var", "void", "yield", "true", "false", "null", "PI", "TAU", "INF", "NAN"]
const CONTROL_FLOW := ["if", "elif", "else", "for", "while", "match", "when", "break", "continue", "pass", "return"]
const BASE_TYPES := ["bool", "int", "float", "String", "StringName", "NodePath", "Vector2", "Vector2i", "Vector3", "Vector3i", "Vector4", "Vector4i", "Rect2", "Rect2i", "Transform2D", "Transform3D", "Basis", "Quaternion", "Plane", "AABB", "Projection", "Color", "RID", "Callable", "Signal", "Dictionary", "Array", "Variant", "PackedByteArray", "PackedInt32Array", "PackedInt64Array", "PackedFloat32Array", "PackedFloat64Array", "PackedStringArray", "PackedVector2Array", "PackedVector3Array", "PackedVector4Array", "PackedColorArray"]

const ADDED_BG := "2ea04338"
const REMOVED_BG := "f8514938"
## Above this many line pairs the diff is not computed line by line.
const MAX_DIFF_CELLS := 1500000

static var _token: RegEx = RegEx.create_from_string(
	"(?<comment>#.*$)"
	+ "|(?<string>[&^]?\"(?:\\\\.|[^\"\\\\])*\"?|[&^]?'(?:\\\\.|[^'\\\\])*'?)"
	+ "|(?<annotation>@\\w+)"
	+ "|(?<nodepath>[$%][A-Za-z_][\\w/]*)"
	+ "|(?<number>\\b(?:0x[0-9a-fA-F_]+|0b[01_]+|\\d[\\d_]*(?:\\.[\\d_]+)?(?:e[+-]?\\d+)?)\\b)"
	+ "|(?<word>\\b[A-Za-z_]\\w*\\b)")
static var _colors := {}


## Editor colors for each kind of token, read once from the editor settings.
static func colors() -> Dictionary:
	if not _colors.is_empty():
		return _colors
	var fallback := {
		"comment": Color(0.5, 0.5, 0.5), "string": Color(1.0, 0.93, 0.63), "annotation": Color(1.0, 0.7, 0.45),
		"nodepath": Color(0.72, 0.76, 0.56), "number": Color(0.63, 1.0, 0.88), "keyword": Color(1.0, 0.44, 0.52),
		"control": Color(1.0, 0.55, 0.8), "type": Color(0.26, 1.0, 0.76), "engine_type": Color(0.56, 1.0, 0.86),
		"function": Color(0.34, 0.7, 1.0), "definition": Color(0.4, 0.9, 1.0),
	}
	var keys := {
		"comment": "comment_color", "string": "string_color", "number": "number_color", "keyword": "keyword_color",
		"control": "control_flow_keyword_color", "type": "base_type_color", "engine_type": "engine_type_color",
		"function": "function_color", "annotation": "gdscript/annotation_color",
		"nodepath": "gdscript/node_path_color", "definition": "gdscript/function_definition_color",
	}
	var settings: EditorSettings = EditorInterface.get_editor_settings() if Engine.is_editor_hint() else null
	for kind in fallback:
		var color: Color = fallback[kind]
		var setting := "text_editor/theme/highlighting/" + str(keys[kind])
		if settings and settings.has_setting(setting) and typeof(settings.get_setting(setting)) == TYPE_COLOR:
			color = settings.get_setting(setting)
		# Comments are a see-through white by default; keep the transparency.
		_colors[kind] = color.to_html(color.a < 1.0)
	return _colors


static func escape(text: String) -> String:
	return text.replace("[", "[lb]")


static func looks_like_gdscript(language: String, code: String) -> bool:
	var lang := language.strip_edges().to_lower()
	if lang in ["gdscript", "gd", "godot"]:
		return true
	if not lang.is_empty():
		return false
	return "func " in code or "extends " in code or "var " in code or "@export" in code or "@onready" in code


## One line of GDScript as BBCode. Works a line at a time, so a multi-line
## string is only colored on its first line.
static func highlight_line(line: String) -> String:
	var palette := colors()
	var out := ""
	var last := 0
	var after_func := false
	for found in _token.search_all(line):
		out += escape(line.substr(last, found.get_start() - last))
		last = found.get_end()
		var text := found.get_string()
		var kind := ""
		for name in ["comment", "string", "annotation", "nodepath", "number"]:
			if not found.get_string(name).is_empty():
				kind = name
				break
		if kind.is_empty():
			if after_func:
				kind = "definition"
			elif text in CONTROL_FLOW:
				kind = "control"
			elif text in KEYWORDS:
				kind = "keyword"
			elif text in BASE_TYPES:
				kind = "type"
			elif text[0] == text[0].to_upper() and text[0] != "_" and text != text.to_upper() and ClassDB.class_exists(text):
				kind = "engine_type"
			elif line.substr(last, 1) == "(":
				kind = "function"
			after_func = text == "func"
		else:
			after_func = false
		out += escape(text) if kind.is_empty() else "[color=#%s]%s[/color]" % [palette[kind], escape(text)]
	return out + escape(line.substr(last))


static func highlight(code: String) -> String:
	var lines: Array[String] = []
	for line in code.split("\n"):
		lines.append(highlight_line(line))
	return "\n".join(lines)


# --- Diffs ------------------------------------------------------------------

## The line-by-line difference between two texts, as [op, line] pairs where
## op is " " (same), "-" (removed) or "+" (added).
static func diff(old_text: String, new_text: String) -> Array:
	var a := old_text.replace("\r\n", "\n").split("\n") if not old_text.is_empty() else PackedStringArray()
	var b := new_text.replace("\r\n", "\n").split("\n") if not new_text.is_empty() else PackedStringArray()
	var ops: Array = []
	# Lines both texts start and end with need no comparing.
	var head := 0
	while head < a.size() and head < b.size() and a[head] == b[head]:
		head += 1
	var tail := 0
	while tail < a.size() - head and tail < b.size() - head and a[a.size() - 1 - tail] == b[b.size() - 1 - tail]:
		tail += 1
	for i in head:
		ops.append([" ", a[i]])
	var n := a.size() - head - tail
	var m := b.size() - head - tail
	if n * m > MAX_DIFF_CELLS:
		for i in n:
			ops.append(["-", a[head + i]])
		for j in m:
			ops.append(["+", b[head + j]])
	elif n > 0 or m > 0:
		# Longest common subsequence, filled from the end so it reads forward.
		var width := m + 1
		var table := PackedInt32Array()
		table.resize((n + 1) * width)
		for i in range(n - 1, -1, -1):
			for j in range(m - 1, -1, -1):
				if a[head + i] == b[head + j]:
					table[i * width + j] = table[(i + 1) * width + j + 1] + 1
				else:
					table[i * width + j] = maxi(table[(i + 1) * width + j], table[i * width + j + 1])
		var x := 0
		var y := 0
		while x < n or y < m:
			if x < n and y < m and a[head + x] == b[head + y]:
				ops.append([" ", a[head + x]])
				x += 1
				y += 1
			elif y < m and (x == n or table[x * width + y + 1] > table[(x + 1) * width + y]):
				ops.append(["+", b[head + y]])
				y += 1
			else:
				ops.append(["-", a[head + x]])
				x += 1
	for i in tail:
		ops.append([" ", a[a.size() - tail + i]])
	return ops


## How many lines a diff adds and removes.
static func stats(ops: Array) -> Vector2i:
	var result := Vector2i.ZERO
	for op in ops:
		if op[0] == "+":
			result.x += 1
		elif op[0] == "-":
			result.y += 1
	return result


## A diff as BBCode: changed lines tinted green or red with a few unchanged
## lines around them, and the rest folded away. Long diffs are cut short.
static func diff_bbcode(ops: Array, gdscript := true, context := 2, max_lines := 80) -> String:
	var keep := PackedByteArray()
	keep.resize(ops.size())
	for index in ops.size():
		if ops[index][0] != " ":
			for near in range(maxi(index - context, 0), mini(index + context + 1, ops.size())):
				keep[near] = 1
	var palette := colors()
	# Changed lines are padded to the same length, so their tint lines up.
	var width := 0
	for index in ops.size():
		if ops[index][0] != " ":
			width = maxi(width, mini(str(ops[index][1]).replace("\t", "    ").length(), 120))
	var out: Array[String] = []
	var skipping := false
	var shown := 0
	for index in ops.size():
		if keep[index] == 0:
			if not skipping and not out.is_empty():
				out.append("[color=#%s]  ⋯[/color]" % palette["comment"])
			skipping = true
			continue
		skipping = false
		if shown >= max_lines:
			var left := 0
			for rest in range(index, ops.size()):
				left += int(keep[rest])
			out.append("[color=#%s]  … %d more line%s[/color]" % [palette["comment"], left, "" if left == 1 else "s"])
			break
		shown += 1
		var op: String = ops[index][0]
		var line: String = str(ops[index][1]).replace("\t", "    ")
		if op != " ":
			line = line.rpad(width)
		var body := highlight_line(line) if gdscript else escape(line)
		match op:
			"+": out.append("[bgcolor=#%s]+ %s [/bgcolor]" % [ADDED_BG, body])
			"-": out.append("[bgcolor=#%s]- %s [/bgcolor]" % [REMOVED_BG, body])
			_: out.append("  " + body)
	return "[code]%s[/code]" % "\n".join(out)
