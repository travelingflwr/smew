"""Drives rex/smew-terminal through a real terminal, on made-up mail: python3 -I rex/test/pty_test.py"""
import fcntl, os, tempfile, pty, select, struct, sys, termios, time
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
def run(cols, steps):
    failed, text = 0, ""
    pid, fd = pty.fork()
    if pid == 0:
        os.environ.update(TERM="xterm-256color", SMEW_HELPER=root + "/test/fake_helper")
        time.sleep(0.2); os.execvp(root + "/smew-terminal", ["smew-terminal"])
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 30, cols, 0, 0))
    for name, keys, want, absent in steps:
        os.write(fd, keys.encode())
        out, end = b"", time.time() + (3.6 if cols == 81 and not keys else {80: 0.9, 81: 1.0}.get(cols, 1.5))
        while time.time() < end:
            if select.select([fd], [], [], 0.05)[0]:
                try: out += os.read(fd, 65536)
                except OSError: break
        drawn = out.decode("utf8", "replace").split("\x1b[?2026h")
        if len(drawn) > 1: text = drawn[-1]  # the last screen drawn; none when nothing changed
        ok = want in text and not (absent and absent in text)
        failed += not ok
        print("ok  " if ok else "FAIL", f"{cols}: {name}")
    os.write(fd, b"q"); _, status = os.waitpid(pid, 0)
    print("ok  " if status == 0 else "FAIL", f"{cols}: quits cleanly")
    return failed + (status != 0)
lists = [("what needs you is first", "", "Needs you", "Last chance"), ("and says what it means", "", "Maren wants a day", None), ("offers are a count", "", "2 offers", "Sale on tents"),
    ("two emails, one thing", "", "Boots arrive Tuesday", "Boots shipped"), ("an unsure one is shown", "", "Something about an account", None), ("old news is folded", "", "1 email about things", "Lamp"),
    ("read", "\r", "Hello from 103", None), ("scroll", " ", "Line 20", "Hello from"), ("back", "\x1b", "Card declined", "Line 20"),
    ("mail that won't load", "j\r", "Couldn't get this", None), ("a fold opens", "\x1b" + "j" * 5 + "\r", "Sale on tents", None),
    ("and its mail", "j\r", "Hello from 101", None), ("and closes", "\x1b\x1b", "2 offers", "Sale on tents")]
wide = [("one column, also when wide", "", "1 newsletter", "Hello from"), ("a thing has all its mail", "jj\r", "Hello from 102", None), ("one after the other", "    ", "Hello from 105", None),
    ("a click picks", "\x1b\x1b[<0;6;5M", "Maren Holt", None), ("another opens", "\x1b[<0;6;5M", "Hello from 103", None)]
slow = [("the list is there while Claude sorts", "", "2 emails not sorted yet", "Needs you"), ("a little later", "", "sorting 2", None), ("and fills in", "", "Needs you", "not sorted yet")]
quick = [("keys work while Claude sorts", "jj", "sorting 2", None)]
down = [("without Claude the mail still opens", "", "couldn't be reached", None), ("by hand", "jj\rj\r", "Hello from 103", None)]
M, D = "\x1b[<35;%d;%dM", "\x1b[<0;%d;%dM" # the pointer moves; a click
hover = [("nothing offered yet", "", "Card declined", "delete all"), ("pointing offers actions", M % (10, 11), "delete", None), ("on a heading too", M % (4, 21), "delete all 2", None),
    ("away hides them", M % (4, 2), "Card declined", "delete all"), ("pointing again", M % (10, 11), "delete", None), ("a click deletes", D % (77, 10), "Deleted 1 email", "Card declined"), ("a click undoes", D % (22, 30), "Card declined", "Deleted")]
deletes = [("starts", "", "Boots arrive", None), ("delete", "jjd", "Deleted 2 emails", "Boots arrive"), ("undo", "u", "Boots arrive", "Deleted"), ("delete a heading", "jjx", "Deleted 2 email", "Refund of"), ("another sends the first", "x", "Deleted", "newsletter"),
    ("and then itself", "", "Maren", "Deleted"), ("mail that changed stays", "kkkkkkkkjd", "Deleted 1 email", "Card declined"), ("and it says so", "", "changed in the meantime", None)]
seens = [("new mail has a dot", "", "• Refund", None), ("seen takes it off the list", "jjjjs", "1 email seen, now in All Mail", "• Refund"), ("undo", "u", "• Refund", None)]
menu = [("the menu opens", D % (2, 1), "What Claude has cost", None), ("All Mail has everything", D % (8, 4), "An old letter", "Needs you"), ("and opens mail", "\r", "Hello from 101", None), ("back to the list", "\x1b\x1b", "Needs you", "An old letter"),
    ("costs", "mjjj\r", "30 threads, worth $0.19", None), ("several are counted", "jj", "delete 2", None), ("seen is sent", "s", "2 emails seen", "Boots arrive"), ("after the hold", "", "Needs you", "emails seen")]
refuse = [("starts", "", "Maren wants", None), ("HEY says no", "d", "Deleted 1", "Maren wants"), ("so it comes back", "", "Maren wants", "Deleted")]
access = [("sign-ins are one question", "", "Was this you? Google, Game Shop", "Sign-in from Phoenix"), ("a strange one is trouble", "", "Strange sign-in blocked", None), ("each is inside", "jjjjj\r", "Sign-in from Phoenix", "Was this you?")]
from concurrent.futures import ThreadPoolExecutor
if len(sys.argv) > 1:
    cols, name = int(sys.argv[1]), sys.argv[2]
    os.environ["SMEW_FAKE"] = sys.argv[3] if len(sys.argv) > 3 else ""
    log = tempfile.NamedTemporaryFile("r")
    os.environ.update(SMEW_LOG=log.name, SMEW_HOLD="3" if cols == 81 else "8")
    failed = run(cols, globals()[name])
    sent = [" ".join(sorted(l.split()[1:])) + " " + l.split()[0] for l in log]
    want = {"deletes": ["7 8 delete", "1 10 9 delete", "4 delete"], "menu": ["2 5 seen"], "refuse": ["3 delete"]}.get(name, [])
    print("ok  " if sent == want else "FAIL", f"{cols}: {name}: only this reached HEY: {sent}")
    sys.exit(bool(failed or sent != want))
import subprocess
jobs = [("81", "menu"), ("80", "hover"), ("81", "deletes"), ("80", "seens"), ("81", "refuse", "refuse"), ("70", "lists"), ("130", "wide"), ("80", "slow", "slow"), ("80", "quick", "slow"), ("80", "down", "down"), ("100", "access", "access")]
with ThreadPoolExecutor(11) as pool:
    done = list(pool.map(lambda j: subprocess.run([sys.executable, "-I", __file__, *j], capture_output=True, text=True), jobs))
print("".join(d.stdout + d.stderr for d in done), end="")
sys.exit(any(d.returncode for d in done))
