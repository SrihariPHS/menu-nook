"""Lines someone might type, by hand and mixed together. The same ones every time."""
import random
random.seed(7)
by_hand = '''25m|25m tea|1h30|1h30m|2h5m10s|90s|3:30pm call mum|3:30 pm call|at 9|at 9 standup|in 20m|every 2h|15:30|0:15|12am|12pm|13pm|24:00|3:75|1.5h|25|25 tea|3 eggs|3m eggs|timer 25|timer tea|1 hour 15 minutes|8d|1h 1h|5m1h|1..5h|.5h|5.|inf|nan|1e3|0x10|+5|-5
call mum tomorrow 4pm|fri 9am standup|pay rent on friday|dinner tonight|dinner tonight at 7|email boss at 5|buy milk today|sat 10am chores|SAT prep|on sat|sun cream|thu 9am review|meeting at 16:30 tomorrow|stretch in 20m|call back in 2 hours|gym tomorrow at 7|Call mum, tomorrow, 4pm|tomorrow|today at 3|by friday 5pm hand in essay|this friday|read 20 pages|put it in 2 boxes|chapter 3|move on|in in 5m|at at 5|lunch @ 1|lunch @ 1 pm sunday|0:30 nap|see you monday — bring cake
note Spanish verbs|note: x|note |notebook|remember x|remember: y|remember to call|remember|todo x|task: y tomorrow|todo |study|study maths 25/5x4|study: art x3|study for the test tomorrow|remind me about this|remind me about this at 5|remind this|remind thistle|text mum hi|text Sam on my way|msg jo: hi|tell nobody hi|message mumble
clip|c|ti|timer|TIMER|clipboard|speak now|floa|music
x.com|https://x.com/home|http://a.b/c?d=e#f|youtu.be/abc|youtube.com/watch?v=abc&t=1|m.youtube.com/shorts/xyz|vimeo.com/1|a.pdf|a.pdf/x|report.docx|web.whatsapp.com|instagram.com/ana|t.me/ana|x.com:80/a|localhost|localhost:3000|1.2.3.4|user@a.com|https://user@a.com|https://a b|ftp://a.b|file:///etc|/etc/hosts|~/a|~a|a\\b.com|-a.com|a-.com|a..com|münchen.de|javascript:alert(1)|mailto:a@b.c|C++ & Swift|hello world|hello|twitter://x|https://a.com/x.mp4|HTTPS://EXAMPLE.COM/A
12*4.5|20% of 80|(3+4)/2|(3+4)/2 =|-2^2|2^3^2|3 x 4|3×4÷2|1/0|1/3|2/3*1000000|0.1+0.2|1,000*3|10%|50%+1|2+|(2+|1e5+1|123456789*987654321|99999999999*99999999999|1/1024/1024|1/30000000|-|--5|5--5|5- -5
clipbaord|clpbrd|vsc|vs code|café|cafe deja|whats app|wahtsapp|call tomorrow|pomodoro|pomo|copies|tmr|timing|timers|studio
0412 345 678|+61 412 345 678|0061 412 345 678|61412345678|(02) 9000 1234|12|@ana.b|ana_b|ana b|ana@b.com|a@b|@|+|+12|555-0100
3|•|0|1,204|(3) WhatsApp|Inbox (12) - me@mail.com|(500) Days of Summer|(Live)|(20+) Facebook|(123456) x|()|)3(
never|15m|2h|2 hours|24h|25h|0|1441|5 days|1 h
Microsoft Word - draft|Book_Final.indd|A.PDF|a.b.pages|The Handbook|cal- mer [12] x [a] [3|  two   spaces  |don’t ask NASA|ÉCOLE ß straße|İstanbul ŞİŞE|日本語 テスト|👋 hi 👨‍👩‍👧
join https://zoom.us/j/1?pwd=a.|see <https://meet.google.com/abc-defg-hij>|(https://teams.microsoft.com/l/meetup-join/1)|https://zoom.us/pricing|https://me@zoom.us/j/1|zoom.us/j/1|https://us02web.zoom.us/j/1, thanks'''
lines = [p for row in by_hand.split('\n') for p in row.split('|')]
bits = '''25m 1h 1h30 90s 3pm 3:30 15:30 4 5 20 in at by on every tomorrow today tonight fri friday sat sun monday tmrw 9am pm a.m. call mum Mum tea eggs Read pages,
note remember study todo timer text 25/5x4 x3 2x 50/10 and the to for, essay! essay? "quoted" x.com https://youtu.be/a 7+3 noon 10:05 10:5 09 0 hours minutes min hr Sam Lee'''.split()
for _ in range(4000):
    lines.append(' '.join(random.choice(bits) for _ in range(random.randint(1, 6))))
for _ in range(1500):
    lines.append(''.join(random.choice('0123456789+-*/^%(). x') for _ in range(random.randint(2, 9))))
for _ in range(800):
    w = list(random.choice(['timer', 'clipboard', 'whatsapp', 'visual studio', 'tomorrow', 'cafe']))
    for _ in range(random.randint(0, 2)):
        i = random.randrange(len(w)); k = random.randrange(3)
        if k == 0: w.pop(i)
        elif k == 1: w[i] = random.choice('abcdefghijklmnopqrstuvwxyz')
        elif i: w[i-1], w[i] = w[i], w[i-1]
        if not w: w = ['a']
    lines.append(''.join(w))
print('\n'.join(l for l in lines if l))
