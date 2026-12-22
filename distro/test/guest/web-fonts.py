"""web-fonts.py PAGE SCREENSHOT: compare the fonts Firefox drew each [data-fonts] line
with against that attribute. The fonts come from the list behind its Inspector's Fonts panel,
which reports what was drawn, not what the style sheet asked for."""
import base64, json, os, socket, subprocess, sys, tempfile, time

page, screenshot = sys.argv[1:]
script = open(__file__.replace(".py", ".js")).read()
profile = tempfile.mkdtemp()
browser = subprocess.Popen(["firefox", "--headless", "--marionette", "--width=1100", "--height=900", "--profile", profile],
                           stderr=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
for _ in range(60):
    try:
        connection = socket.create_connection(("127.0.0.1", 2828))
        break
    except OSError:
        time.sleep(0.5)
else:
    sys.exit("Firefox opened no Marionette port")
wire = connection.makefile("rwb")


def message():  # LENGTH:JSON
    length = b""
    while (byte := wire.read(1)) != b":":
        if not byte:
            sys.exit("Firefox closed the connection")
        length += byte
    return json.loads(wire.read(int(length)))


def call(method, **params):
    data = json.dumps([0, 1, method, params]).encode()
    wire.write(b"%d:%s" % (len(data), data))
    wire.flush()
    _, _, error, result = message()
    if error:
        sys.exit(f"{method}: {error['message']}")
    return result


message()  # the greeting
call("WebDriver:NewSession")
call("WebDriver:Navigate", url=f"file://{page}")
lines = call("WebDriver:ExecuteScript", sandbox="system", args=[], script=script + "return drawnFonts();")["value"]
failed = 0
for line in lines:
    want, got = sorted(line["want"]), sorted(set(line["got"]))
    failed += got != want
    print("ok  " if got == want else "FAIL", line["text"], "->", ", ".join(got), "" if got == want else f"wanted {', '.join(want)}")
with open(screenshot, "wb") as out:
    out.write(base64.b64decode(call("WebDriver:TakeScreenshot", full=True)["value"]))
browser.kill()
sys.exit(1 if failed or not lines else 0)
