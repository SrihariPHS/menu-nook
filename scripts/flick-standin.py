#!/usr/bin/env python3
"""Speaks Flick's side of the notch link, so Nook's can be checked without a model, a microphone or control of the Mac.
  flick-standin.py <socket> <log>       what you send decides what happens: "allow", "fail", "long", "slow", else it answers"""
import json, os, socket, sys, threading, time

path, log = sys.argv[1], open(sys.argv[2], "w", buffering=1)
if os.path.exists(path): os.unlink(path)
door = socket.socket(socket.AF_UNIX); door.bind(path); door.listen(2)
base = dict(phase="Ready", mark="sparkle", ready=True, canSubmit=True, engine="Test model", model="a", claude=False, effort=1, focus="Notes", room="normal",
            models=[dict(id="a", name="Model A"), dict(id="b", name="Model B")], voiceUnmute=True, tuck=True, draft="", draftNumber=0)


def serve(c):
    s, lock, turn = dict(base), threading.Lock(), [0]
    def put(**k):
        with lock:
            s.update(k)
            try: c.sendall((json.dumps(dict(state=s)) + "\n").encode())
            except OSError: pass
    def say(**k): c.sendall((json.dumps(k) + "\n").encode())
    def work(words, mine):
        def still(): return turn[0] == mine
        time.sleep(0.5)
        if not still(): return
        put(phase="Opening Mail", mark="macwindow")
        if "allow" in words:
            time.sleep(0.6)
            if still(): put(access="Let Flick use Mail?", accessKey="k1", phase="Waiting for you")
            return
        if "slow" in words: return
        time.sleep(0.8)
        if still(): done(words)
    def done(words, answer=None):
        failed = "fail" in words
        put(busy=False, steerable=False, phase="Blocked" if failed else "Ready", mark="exclamationmark.triangle" if failed else "sparkle", failed=failed, unread=True, canSubmit=True,
            answer=answer or ("**Done.** " + "Here is what I found in your notes. " * (40 if "long" in words else 2)))
    say(hello="flick", version=1); put()
    waiting = b""
    while True:
        try: got = c.recv(65536)
        except OSError: break
        if not got: break
        waiting += got
        while b"\n" in waiting:
            line, waiting = waiting.split(b"\n", 1)
            log.write(line.decode() + "\n")
            d = json.loads(line); what = d.get("do")
            if what == "draft": put(draft=d["text"], draftNumber=d["number"])
            elif what == "submit":
                turn[0] += 1
                put(draft="", draftNumber=d["number"], question=d["text"], answer="", busy=True, unread=False, failed=False, phase="Thinking", mark="sparkle", started=time.time())
                threading.Thread(target=work, args=(d["text"], turn[0]), daemon=True).start()
            elif what == "answer":
                if d["key"] == s.get("accessKey"): put(access="", accessKey=""); done("", "Opened Mail." if d["allow"] else "I left Mail alone.")
            elif what == "stop": turn[0] += 1; put(busy=False, phase="Stopped", mark="sparkle", access="", accessKey="")
            elif what == "pause": turn[0] += 1; put(busy=False, paused=True, phase="Paused", mark="pause")
            elif what in ("resume", "discard"): put(paused=False, phase="Ready")
            elif what == "seen": put(unread=False)
            elif what == "new": put(question="", answer="")
            elif what == "talk": put(call=True, listening=True, phase="Listening", mark="waveform", caption="open my downloads", callStarted=time.time()); say(level=0.6)
            elif what == "mute": put(muted=not s.get("muted", False))
            elif what == "hangup": put(call=False, listening=False, phase="Ready", mark="sparkle", caption="")
            elif what == "attach": put(attachment=os.path.basename(d["path"]))
            elif what == "detach": put(attachment="")
            elif what == "engine" and "model" in d: put(model=d["model"], engine=dict(a="Test model", b="Model B")[d["model"]])
            elif what == "quit": c.close(); os._exit(0)
            elif what == "test-show": say(show=d["how"])
    log.write("gone\n")


while True: threading.Thread(target=serve, args=(door.accept()[0],), daemon=True).start()
