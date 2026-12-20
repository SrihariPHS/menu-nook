"""What Nook for Windows understands, with no window: typed commands, times, sums and search.

Nothing here runs a shell, a script or an expression. It mirrors the Mac's NookCore (TypedSearch, TimeInput).
"""
import ast, datetime as dt, math, operator, re, unicodedata
from urllib.parse import urlparse

# MARK: Sums

OPS = {ast.Add: operator.add, ast.Sub: operator.sub, ast.Div: operator.truediv, ast.Mult: operator.mul,
       ast.Mod: operator.mod, ast.Pow: operator.pow}


def calculate(text):
    """A sum typed in plain numbers: 17*23, 2^10, (4+5)/3, 20% of 80. ValueError when it isn't one."""
    text = text.strip().replace('×', '*').replace('÷', '/').replace('^', '**').replace(',', '')
    of = re.fullmatch(r'(\d+(?:\.\d+)?)\s*%\s*of\s*(\d+(?:\.\d+)?)', text, re.I)
    if of:
        return format(float(of[1]) * float(of[2]) / 100, '.12g')
    if len(text) > 100 or not re.fullmatch(r'[0-9. (+*/%)-]+', text) or not re.search(r'\d\s*[-+*/%]', text):
        raise ValueError()

    def visit(node):
        if isinstance(node, ast.Constant) and type(node.value) in (float, int):
            return float(node.value)
        if isinstance(node, ast.UnaryOp) and isinstance(node.op, (ast.USub, ast.UAdd)):
            return visit(node.operand) * (-1 if isinstance(node.op, ast.USub) else 1)
        if isinstance(node, ast.BinOp) and type(node.op) in OPS:
            left, right = visit(node.left), visit(node.right)
            if isinstance(node.op, ast.Pow) and (abs(right) > 64 or abs(left) > 1e6):
                raise ValueError()
            return OPS[type(node.op)](left, right)
        raise ValueError()

    try:
        result = visit(ast.parse(text, mode='eval').body)
    except (SyntaxError, ZeroDivisionError, OverflowError):
        raise ValueError()
    if not math.isfinite(result):
        raise ValueError()
    return format(result, '.12g')


# MARK: Times

UNITS = {'s': 1, 'sec': 1, 'secs': 1, 'second': 1, 'seconds': 1, 'm': 60, 'min': 60, 'mins': 60, 'minute': 60,
         'minutes': 60, 'h': 3600, 'hr': 3600, 'hrs': 3600, 'hour': 3600, 'hours': 3600}


def duration(text):
    """Seconds in "25m", "1h30", "1h 30m", "90s", "2 hours", "1:30" (minutes:seconds), or None."""
    t = text.strip().lower()
    m = re.fullmatch(r'(\d{1,3}):([0-5]\d)', t)
    if m:
        return int(m[1]) * 60 + int(m[2])
    m = re.fullmatch(r'(\d{1,2})h\s*(\d{1,2})(?:m|min)?', t)
    if m:
        return int(m[1]) * 3600 + int(m[2]) * 60
    total, rest = 0, t
    if not rest:
        return None
    while rest:
        m = re.match(r'(\d+(?:\.\d+)?)\s*([a-z]+)\s*', rest)
        if not m or m[2] not in UNITS:
            return None
        total += float(m[1]) * UNITS[m[2]]
        rest = rest[m.end():]
    return round(total)


def clock_time(text, now=None):
    """Seconds until "3:30pm", "at 9", "at 17:45", or None. A time already past today means tomorrow."""
    now = now or dt.datetime.now()
    m = re.fullmatch(r'(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)?', text.strip().lower())
    if not m or (not text.strip().lower().startswith('at') and not m[2] and not m[3]):
        return None
    hour, minute = int(m[1]), int(m[2] or 0)
    if minute > 59 or hour > 23 or (m[3] and not 1 <= hour <= 12):
        return None
    if m[3] == 'pm' and hour < 12:
        hour += 12
    if m[3] == 'am' and hour == 12:
        hour = 0
    when = now.replace(hour=hour, minute=minute, second=0, microsecond=0)
    if when <= now:
        when += dt.timedelta(days=1)
    return round((when - now).total_seconds())


def timer(text, now=None):
    """(seconds, name) for a timer: "25m tea", "tea 25m", "timer 5 minutes", "in 20m", "at 3:30pm call", or None."""
    words = text.strip().split()
    if words and words[0].lower() in ('timer', 'in'):
        words = words[1:]
    # The longest run of words from either end that reads as a time; the rest is its name.
    for n in range(min(4, len(words)), 0, -1):
        for head in (True, False):
            part = ' '.join(words[:n] if head else words[-n:])
            name = ' '.join(words[n:] if head else words[:-n])
            seconds = duration(part)
            if seconds is None:
                seconds = clock_time(part, now)
            if seconds is not None:
                if not 1 <= seconds <= 86400:
                    raise ValueError('Choose between 1 second and 24 hours.')
                return seconds, name.strip()
    return None


def short(seconds):
    """25m, 1h 30m, 45s: how long, in a few letters."""
    seconds = max(0, round(seconds))
    if seconds < 60:
        return f'{seconds}s'
    h, m = divmod(round(seconds / 60), 60)
    return f'{h}h {m}m' if h and m else f'{h}h' if h else f'{m}m'


def countdown(seconds):
    """What a folded timer shows: whole minutes, rounded up (25m until 24:00 is left), then the last minute's seconds."""
    if seconds < 60:
        return clock(seconds)
    minutes = math.ceil(seconds / 60)
    h, m = divmod(minutes, 60)
    return f'{h}h {m}m' if h and m else f'{h}h' if h else f'{m}m'


def clock(seconds):
    """24:59 or 1:02:03, as a countdown shows it."""
    seconds = max(0, math.ceil(seconds))
    h, rest = divmod(seconds, 3600)
    m, s = divmod(rest, 60)
    return f'{h}:{m:02}:{s:02}' if h else f'{m}:{s:02}'


# MARK: Search

def words(text):
    """Letters and numbers only, without case or accents."""
    plain = unicodedata.normalize('NFKD', text).encode('ascii', 'ignore').decode().casefold()
    return [w for w in re.split(r'[^0-9a-z]+', plain) if w]


def stem(w):
    for ending in ('ings', 'ing', 'ies', 'es', 'ed', 's'):
        if len(w) > len(ending) + 2 and w.endswith(ending):
            return w[:-3] + 'y' if ending == 'ies' else w[:-len(ending)]
    return w


def distance(a, b, limit):
    """Edits between two short words, a swap of neighbours counting as one. Stops early past `limit`."""
    if abs(len(a) - len(b)) > limit:
        return limit + 1
    if not a or not b:
        return max(len(a), len(b))
    before, row = [0] * (len(b) + 1), list(range(len(b) + 1))
    for i in range(1, len(a) + 1):
        now = [i] + [0] * len(b)
        for j in range(1, len(b) + 1):
            cost = 0 if a[i - 1] == b[j - 1] else 1
            now[j] = min(row[j] + 1, now[j - 1] + 1, row[j - 1] + cost)
            if i > 1 and j > 1 and a[i - 1] == b[j - 2] and a[i - 2] == b[j - 1]:
                now[j] = min(now[j], before[j - 2] + 1)
        if min(now) > limit:
            return limit + 1
        before, row = row, now
    return row[len(b)]


def close(w, target):
    """The same word, its ending aside, or one slip from how it starts (two for long words)."""
    if target.startswith(w):
        return True
    if len(w) >= 4 and stem(w) == stem(target):
        return True
    if len(w) < 4:
        return False
    allowed = 2 if len(w) >= 8 else 1
    shortest, longest = max(1, len(w) - allowed), min(len(target), len(w) + 1)
    return any(distance(w, target[:n], allowed) <= allowed for n in range(shortest, longest + 1))


def in_order(typed, text):
    """How far into `text` the letters of `typed` run, in order and from its first letter, or None."""
    if not typed or not text or typed[0] != text[0]:
        return None
    at = 0
    for ch in typed:
        at = text.find(ch, at)
        if at < 0:
            return None
        at += 1
    return at


SURE = 40


def score(typed, name, also=()):
    """How well `name` answers what was typed, or None. Higher wins: 100 exact … 15 letters in order."""
    want, parts = words(typed), words(name)
    others = [words(a) for a in also]
    whole, plain = ''.join(want), ''.join(parts)
    if not whole or not plain:
        return None
    if plain == whole:
        return 100
    if any(''.join(o) == whole for o in others):
        return 95
    if len(whole) >= 4 and stem(whole) == stem(plain):
        return 92
    if plain.startswith(whole):
        return 90

    def every(pool):
        return all(any(p.startswith(w) for p in pool) for w in want)
    # A word can also be the initials of words side by side: "vs" for Visual Studio.
    runs = [''.join(p[0] for p in parts[i:i + n]) for n in (2, 3) for i in range(len(parts) - n + 1)]
    pool = parts + [w for o in others for w in o]
    if every(parts):
        return 75
    if len(want) > 1 and all(any(p.startswith(w) for p in parts) or w in runs for w in want):
        return 70
    if len(whole) > 1 and ''.join(p[0] for p in parts).startswith(whole):
        return 65
    if any(''.join(o).startswith(whole) for o in others):
        return 60
    if every(pool):
        return 40

    def near(pool):
        return all(any(close(w, p) for p in pool) for w in want)
    if near(parts):
        return 35
    if near(pool):
        return 30
    if len(whole) > 2 and whole in plain:
        return 20
    if len(whole) > 2 and len(want) == 1:
        span = in_order(whole, plain)
        if span is not None and span <= len(whole) + len(whole) // 2 + 1:
            return 15
    return None


# MARK: What was typed

def command(text, now=None):
    """What typing this and pressing Enter does: (kind, value).

    kinds: home, timer (seconds, name), result (the sum), todo, note, flick, search, web, open (a name to find).
    """
    text = text.strip()
    if not text:
        return 'home', ''
    verb, _, body = text.partition(' ')
    if verb.lower() in ('todo', 'note', 'flick', 'search', 'open'):
        return verb.lower(), body.strip()
    if verb.lower() == 'remind' and body:
        return 'todo', body.strip()
    found = timer(text, now)
    if found:
        return 'timer', found
    try:
        return 'result', calculate(text)
    except ValueError:
        pass
    url = urlparse(text if '://' in text else 'https://' + text)
    if url.scheme == 'https' and url.hostname and '.' in url.hostname and ' ' not in text and re.fullmatch(r'[\w.-]+', url.hostname):
        if '://' in text or re.search(r'\.(com|org|net|io|dev|app|au|uk|co|ai|edu|gov)(/|$)', text, re.I):
            return 'web', text if '://' in text else 'https://' + text
    return 'open', text


def looks_like_a_task(text):
    """A sentence (three words or more) is most likely something to do, not a name to find."""
    return len(text.split()) >= 3
