@tool
extends RefCounted
## Converts the subset of Markdown that chat models actually produce into
## BBCode for a RichTextLabel. Tolerates half-written input while streaming.

static var _bold: RegEx = RegEx.create_from_string("\\*\\*(.+?)\\*\\*")
static var _italic: RegEx = RegEx.create_from_string("(?<![\\*\\w])\\*(?!\\s)([^\\*\\n]+?)(?<!\\s)\\*(?![\\*\\w])")
static var _inline_code: RegEx = RegEx.create_from_string("`([^`\\n]+)`")
static var _link: RegEx = RegEx.create_from_string("\\[lb\\]([^\\]\\n]+)\\]\\((https?://[^\\s\\)]+)\\)")
static var _heading: RegEx = RegEx.create_from_string("^(#{1,6})\\s+(.*)$")
static var _bullet: RegEx = RegEx.create_from_string("^(\\s*)[-\\*\\+]\\s+(.*)$")
## A project path, optionally with a line number: res://player.gd:12
static var _res_path: RegEx = RegEx.create_from_string("res://[\\w\\-./]*[\\w\\-/](?::\\d+)?")

const CodeView := preload("res://addons/maxwell/ui/code_view.gd")


## `code_blocks`, when given, is filled with the text of each fenced block,
## and each block gets "copy:N" and "insert:N" links for the caller to handle.
## Project paths become links whose target is the path itself.
static func to_bbcode(markdown: String, code_color: Color = Color(0.6, 0.8, 1.0), code_blocks: Variant = null) -> String:
	var color := code_color.to_html(false)
	var out: Array[String] = []
	var in_code := false
	var language := ""
	var code: Array[String] = []
	var table: Array = []
	for raw_line in markdown.replace("\r\n", "\n").split("\n"):
		var line := raw_line.replace("[", "[lb]")
		# Rows of a table are collected and written out when the table ends.
		var is_row := not in_code and raw_line.strip_edges().begins_with("|") and raw_line.strip_edges().length() > 1
		if is_row:
			table.append(line.strip_edges())
			continue
		if not table.is_empty():
			out.append(_table(table, color))
			table = []
		if raw_line.strip_edges().begins_with("```"):
			in_code = not in_code
			if in_code:
				language = raw_line.strip_edges().trim_prefix("```")
				code = []
			else:
				out.append(_code_block(language, code, color, code_blocks))
			continue
		if in_code:
			code.append(raw_line)
			continue

		var heading := _heading.search(line)
		if heading:
			var size := 20 - 2 * mini(heading.get_string(1).length(), 3)
			out.append("[font_size=%d][b]%s[/b][/font_size]" % [_scaled(size + 2), _inline(heading.get_string(2), color)])
			continue
		var bullet := _bullet.search(line)
		if bullet:
			out.append("%s• %s" % [bullet.get_string(1), _inline(bullet.get_string(2), color)])
			continue
		out.append(_inline(line, color))

	if not table.is_empty():
		out.append(_table(table, color))
	if in_code:
		# Still being written: show what there is, without the links.
		out.append(_code_block(language, code, color, null))
	return "\n".join(out)


## A font size in real pixels: the editor may be scaled for a dense screen.
static func _scaled(size: int) -> int:
	return roundi(size * EditorInterface.get_editor_scale()) if Engine.is_editor_hint() else size


static func _code_block(language: String, code: Array[String], color: String, code_blocks: Variant) -> String:
	var text := "\n".join(code)
	var body := CodeView.highlight(text) if CodeView.looks_like_gdscript(language, text) else CodeView.escape(text)
	var header := ""
	if typeof(code_blocks) == TYPE_ARRAY:
		var index: int = code_blocks.size()
		code_blocks.append(text)
		var label := language.strip_edges() if not language.strip_edges().is_empty() else "code"
		header = "[font_size=%d][color=#ffffff80]%s   [/color][color=#%s][url=copy:%d]Copy[/url]   [url=insert:%d]Insert at cursor[/url][/color][/font_size]\n" % [_scaled(11), CodeView.escape(label), color, index, index]
	# A one-cell table, so the background is a solid block and not a strip
	# behind each line.
	return "%s[table=1][cell expand=1 bg=#00000050 padding=8,6,8,6][code]%s[/code][/cell][/table]" % [header, body]


static func _inline(line: String, color: String) -> String:
	# Inline code first, parked behind placeholders so * and _ inside it survive.
	var spans: Array[String] = []
	var result := ""
	var last := 0
	for found in _inline_code.search_all(line):
		result += line.substr(last, found.get_start() - last)
		result += "\u0001%d\u0001" % spans.size()
		var span := "[color=#%s][code]%s[/code][/color]" % [color, found.get_string(1)]
		var target := found.get_string(1).replace("[lb]", "[")
		var path := _res_path.search(target)
		if path and path.get_string() == target:
			span = "[url=%s]%s[/url]" % [target, span]
		spans.append(span)
		last = found.get_end()
	result += line.substr(last)

	result = _bold.sub(result, "[b]$1[/b]", true)
	result = _italic.sub(result, "[i]$1[/i]", true)
	result = _link.sub(result, "[url=$2]$1[/url]", true)
	result = _res_path.sub(result, "[url=$0]$0[/url]", true)
	for i in spans.size():
		result = result.replace("\u0001%d\u0001" % i, spans[i])
	return result


## Turns Markdown table rows ("| a | b |") into a BBCode table. The
## "|---|---|" line under the header is dropped and the header made bold.
static func _table(rows: Array, color: String) -> String:
	var parsed: Array = []
	var columns := 0
	var has_header := false
	for row: String in rows:
		var cells: Array = Array(row.trim_prefix("|").trim_suffix("|").split("|"))
		var is_separator := true
		for cell: String in cells:
			if cell.strip_edges().lstrip(":-").length() > 0 or cell.strip_edges().is_empty():
				is_separator = false
		if is_separator:
			has_header = parsed.size() == 1
			continue
		parsed.append(cells)
		columns = maxi(columns, cells.size())
	if parsed.is_empty() or columns == 0:
		return ""
	var out := "[table=%d]" % columns
	for r in parsed.size():
		for c in columns:
			var text := _inline(str(parsed[r][c]).strip_edges(), color) if c < parsed[r].size() else ""
			if r == 0 and has_header:
				text = "[b]%s[/b]" % text
			out += "[cell padding=0,2,16,2]%s[/cell]" % text
	return out + "[/table]"
