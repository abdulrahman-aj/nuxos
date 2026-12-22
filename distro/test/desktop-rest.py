# The rest of the desktop suite: does the same home work after a reboot and a rebuild (switch to a
# changed generation)?
machine.shutdown()
machine.start()
machine.wait_for_unit("multi-user.target")
graphical_login("boot2")
keyring("boot2")
niri_layers("boot2")

dux = lambda: user("systemctl --user show -P InvocationID dms.service")[1].strip()  # empty when it isn't running
before = dux()
status, out = machine.execute("/run/current-system/specialisation/rebuilt/bin/switch-to-configuration test 2>&1", timeout=600)
hello = user("hello")[0]
answer = lock_answer(*user("dms ipc call lock isLocked"))
after = dux()
record("rebuild: a changed system switches, and Dux keeps running", "pass" if before and (status, hello, answer, after) == (0, 0, False, before) else "fail",
       f"switch exit={status} hello exit={hello} locked={answer} Dux {before} -> {after} {out[-2000:]}",
       unproven="a broken switch needs a second system, which the short negative suite would have to build")
no_failed_units("rebuild")
