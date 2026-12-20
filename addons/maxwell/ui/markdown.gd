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


static func to_bbcode(markdown: String, code_color: Color = Color(0.6, 0.8, 1.0)) -> String:
	var color := code_color.to_html(false)
	var out: Array[String] = []
	var in_code := false
	for raw_line in markdown.replace("\r\n", "\n").split("\n"):
		var line := raw_line.replace("[", "[lb]")
		if raw_line.strip_edges().begins_with("```"):
			in_code = not in_code
			out.append("[bgcolor=#00000050][code]" if in_code else "[/code][/bgcolor]")
			continue
		if in_code:
			out.append(line)
			continue

		var heading := _heading.search(line)
		if heading:
			var size := 20 - 2 * mini(heading.get_string(1).length(), 3)
			out.append("[font_size=%d][b]%s[/b][/font_size]" % [size + 2, _inline(heading.get_string(2), color)])
			continue
		var bullet := _bullet.search(line)
		if bullet:
			out.append("%s• %s" % [bullet.get_string(1), _inline(bullet.get_string(2), color)])
			continue
		out.append(_inline(line, color))

	if in_code:
		out.append("[/code][/bgcolor]")
	# The fence markers took a line each; glue them to the code they wrap.
	return "\n".join(out).replace("[code]\n", "[code]").replace("\n[/code]", "[/code]")


static func _inline(line: String, color: String) -> String:
	# Inline code first, parked behind placeholders so * and _ inside it survive.
	var spans: Array[String] = []
	var result := ""
	var last := 0
	for found in _inline_code.search_all(line):
		result += line.substr(last, found.get_start() - last)
		result += "\u0001%d\u0001" % spans.size()
		spans.append("[color=#%s][code]%s[/code][/color]" % [color, found.get_string(1)])
		last = found.get_end()
	result += line.substr(last)

	result = _bold.sub(result, "[b]$1[/b]", true)
	result = _italic.sub(result, "[i]$1[/i]", true)
	result = _link.sub(result, "[url=$2]$1[/url]", true)
	for i in spans.size():
		result = result.replace("\u0001%d\u0001" % i, spans[i])
	return result
