# The rest of the desktop suite: does the same home work after a reboot and a rebuild (switch to a
# changed generation)?
machine.shutdown()
machine.start()
machine.wait_for_unit("multi-user.target")
graphical_login("boot2")
keyring("boot2")
niri_layers("boot2")

status, out = machine.execute(
    "/run/current-system/specialisation/rebuilt/bin/switch-to-configuration test 2>&1 | tail -15; su - tester -c hello", timeout=600)
answer = lock_answer(*user("dms ipc call lock isLocked"))
record("rebuild: a changed system switches, and Dux keeps running", "pass" if status == 0 and answer is False else "fail",
       f"exit={status} locked={answer} {out}",
       unproven="a broken switch needs a second system, which the short negative suite would have to build")
no_failed_units("rebuild")
