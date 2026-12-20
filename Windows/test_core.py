import pytest
from core import command

def test_commands():
    assert command('timer 5 minutes')==('timer',300)
    assert command('17 × 23')==('result','391')
    assert command('note 3 × 4')==('note','3 × 4')
    assert command('flick open Maps')==('flick','open Maps')
    assert command('file:///secret')[0]!='web'
    for text in ('0s','25h'):
        with pytest.raises(ValueError):command(text)
