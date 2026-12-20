import datetime as dt
import pytest
from core import calculate, clock, clock_time, countdown, command, duration, looks_like_a_task, score, short, timer, SURE

NOON = dt.datetime(2026, 12, 20, 12, 0, 0)


def test_commands():
    assert command('timer 5 minutes') == ('timer', (300, ''))
    assert command('25m tea') == ('timer', (1500, 'tea'))
    assert command('tea 1h30') == ('timer', (5400, 'tea'))
    assert command('at 3:30pm call mum', NOON) == ('timer', (12600, 'call mum'))
    assert command('17 × 23') == ('result', '391')
    assert command('20% of 80') == ('result', '16')
    assert command('note 3 × 4') == ('note', '3 × 4')
    assert command('flick open Maps') == ('flick', 'open Maps')
    assert command('example.com') == ('web', 'https://example.com')
    assert command('https://example.org/a?b=1')[0] == 'web'
    assert command('file:///secret')[0] != 'web'
    assert command('notepad') == ('open', 'notepad')
    assert command('') == ('home', '')
    for text in ('0s', '25h'):
        with pytest.raises(ValueError):
            command(text)


def test_times():
    assert duration('90s') == 90 and duration('2 hours') == 7200 and duration('1:30') == 90 and duration('1h 30m') == 5400
    assert duration('tea') is None and duration('') is None
    assert clock_time('9', NOON) is None
    assert clock_time('at 9', NOON) == 21 * 3600
    assert clock_time('17:45', NOON) == 5 * 3600 + 45 * 60
    assert timer('buy milk tomorrow') is None
    assert short(1500) == '25m' and short(5400) == '1h 30m' and short(45) == '45s' and short(7200) == '2h'
    assert clock(1499.2) == '25:00' and clock(3723) == '1:02:03'
    assert countdown(1499.2) == '25m' and countdown(1440.5) == '25m' and countdown(1439) == '24m' and countdown(3700) == '1h 2m' and countdown(42.3) == '0:43'


def test_sums_refuse_anything_else():
    assert calculate('2^10') == '1024' and calculate('(4+5)/3') == '3'
    for text in ('__import__("os")', '9**9**9', '1/0', '12', 'abc'):
        with pytest.raises(ValueError):
            calculate(text)


def test_search_forgives_slips_endings_and_missing_letters():
    assert score('timer', 'Timer') == 100
    assert score('timers', 'Timer') == 92
    assert score('note', 'Notepad') == 90
    assert score('vs code', 'Visual Studio Code', ['code']) >= SURE
    assert score('vsc', 'Visual Studio Code') == 65
    assert score('clipbaord', 'Clipboard') and score('clipbaord', 'Clipboard') < SURE
    assert score('clpbrd', 'Clipboard') == 15
    assert score('spotfy', 'Spotify') and score('calender', 'Calendar')
    for typed, name in [('zzz', 'Timer'), ('cat', 'Calendar'), ('music', 'Messages'), ('tea', 'Terminal'), ('plan', 'Photos')]:
        assert score(typed, name) is None, (typed, name)
    assert looks_like_a_task('call the bank tomorrow') and not looks_like_a_task('word')
