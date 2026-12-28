import colorsys
import json
import re
import sys

LABELS = {"hex": "Hex", "rgb": "RGB", "hsl": "HSL"}
NUMBER = r"([0-9]{1,3}(?:\.[0-9]{1,6})?)"
SEPARATOR = r"(?: ?, ?| )"

TARGET = re.compile(r"^(.+?) (?:to|in|as) (hex|rgb|hsl)$")
UNFINISHED_TARGET = re.compile(r"^(.+?) (?:t|i|a|(?:to|in|as)(?: (?:h|he|hs|r|rg))?)$")
HEX = re.compile(r"^#([0-9a-f]{6}|[0-9a-f]{3})$")
BARE_HEX = re.compile(r"^[0-9a-f]{6}$")
FUNCTION = re.compile(r"^(rgb|hsl) ?\( ?(.+?) ?\)$")
SPACED = re.compile(r"^(rgb|hsl) ([0-9].*)$")
RGB_VALUES = re.compile("^" + SEPARATOR.join([NUMBER] * 3) + "$")
RGB_PERCENTAGES = re.compile("^" + SEPARATOR.join([NUMBER + "%"] * 3) + "$")
HSL_VALUES = re.compile(
    "^" + NUMBER + "(?:deg|°)?" + SEPARATOR + NUMBER + "%?" + SEPARATOR + NUMBER + "%?$"
)


def round_half_up(value):
    return int(round(value, 6) + 0.5)


def read_numbers(pattern, text, limits):
    match = pattern.match(text)
    if not match:
        return None
    numbers = [float(group) for group in match.groups()]
    if any(number > limit for number, limit in zip(numbers, limits)):
        return None
    return numbers


def parse_hex(digits):
    if len(digits) == 3:
        digits = "".join(digit * 2 for digit in digits)
    return tuple(int(digits[start:start + 2], 16) for start in (0, 2, 4))


def parse_rgb(text):
    values = read_numbers(RGB_VALUES, text, (255, 255, 255))
    if values:
        return tuple(round_half_up(value) for value in values)
    percentages = read_numbers(RGB_PERCENTAGES, text, (100, 100, 100))
    if percentages:
        return tuple(round_half_up(value * 255 / 100) for value in percentages)
    return None


def parse_hsl(text):
    values = read_numbers(HSL_VALUES, text, (360, 100, 100))
    if not values:
        return None
    hue, saturation, lightness = values
    channels = colorsys.hls_to_rgb(hue % 360 / 360, lightness / 100, saturation / 100)
    return tuple(round_half_up(channel * 255) for channel in channels)


def parse_color(text, target):
    match = HEX.match(text)
    if match:
        return "hex", parse_hex(match.group(1))
    match = FUNCTION.match(text) or SPACED.match(text)
    if match:
        kind, values = match.groups()
        return kind, parse_rgb(values) if kind == "rgb" else parse_hsl(values)
    if target in ("rgb", "hsl") and BARE_HEX.match(text):
        return "hex", parse_hex(text)
    if target in ("hex", "hsl"):
        return "rgb", parse_rgb(text)
    return None, None


def format_color(kind, rgb):
    if kind == "hex":
        return "#{:02x}{:02x}{:02x}".format(*rgb)
    if kind == "rgb":
        return "rgb({}, {}, {})".format(*rgb)
    hue, lightness, saturation = colorsys.rgb_to_hls(*(channel / 255 for channel in rgb))
    return "hsl({}, {}%, {}%)".format(
        round_half_up(hue * 360) % 360,
        round_half_up(saturation * 100),
        round_half_up(lightness * 100),
    )


def split_target(text):
    match = TARGET.match(text)
    if match:
        return match.groups()
    match = UNFINISHED_TARGET.match(text)
    if match:
        return match.group(1), None
    return text, None


def rows_for(query):
    text = " ".join(query.lower().split()).rstrip("; ")
    if text.startswith("convert "):
        text = text[len("convert "):]
    source, target = split_target(text)
    kind, rgb = parse_color(source, target)
    if rgb is None:
        return []
    if target and target != kind:
        kinds = [target]
    else:
        kinds = [other for other in LABELS if other != kind]
    rows = []
    for other in kinds:
        value = format_color(other, rgb)
        rows.append({
            "name": value,
            "detail": "{} for {}".format(LABELS[other], source),
            "icon": "paintpalette",
            "copy": value,
        })
    return rows


def main():
    for line in sys.stdin.buffer:
        try:
            event = json.loads(line)
        except (ValueError, RecursionError):
            continue
        if not isinstance(event, dict) or event.get("event") != "typed":
            continue
        query = event.get("query")
        if not isinstance(query, str):
            continue
        print(json.dumps({"query": query, "rows": rows_for(query)}), flush=True)


if __name__ == "__main__":
    main()
