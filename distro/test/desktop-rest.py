# The rest of the desktop suite: does the same home work after a reboot and a rebuild (switch to a
# changed generation)?
machine.succeed("timedatectl set-timezone Asia/Tokyo")
machine.shutdown()
machine.start()
machine.wait_for_unit("multi-user.target")
graphical_login("boot2")
keyring("boot2")
niri_layers("boot2")

# The greeter's user manager stops 10 seconds after the login. A switch fails if it asks that one to
# reload while it stops.
machine.wait_until_fails("systemctl is-active user@$(id -u dms-greeter).service", timeout=60)
dux = lambda: user("systemctl --user show -P InvocationID dms.service")[1].strip()  # empty when it isn't running
before = dux()
status, out = machine.execute("/run/current-system/specialisation/rebuilt/bin/switch-to-configuration test 2>&1", timeout=600)
hello = user("hello")[0]
answer = lock_answer(*user("dms ipc call lock isLocked"))
after = dux()
record("rebuild: a changed system switches, and Dux keeps running", "pass" if before and (status, hello, answer, after) == (0, 0, False, before) else "fail",
       f"switch exit={status} hello exit={hello} locked={answer} Dux {before} -> {after} {out[-2000:]}")
# Dux is still the one from before, and nobody logged out.
opened, detail = open_launcher(lambda: user("dms ipc call spotlight openQuery Zebra"))
settle(2, "the launcher searches")
machine.send_key("ret")
started = opened and until(lambda: machine.execute("test -e /tmp/zebra-started")[0] == 0, 20)
shot("rebuild-launcher")
record("rebuild: Dux's launcher starts an app that the new system brought", "pass" if started else "fail", detail)
zone = machine.succeed("timedatectl show -P Timezone").strip()
record("rebuild: the time zone set with timedatectl stays after a restart and a rebuild", "pass" if zone == "Asia/Tokyo" else "fail", zone)
no_failed_units("rebuild")
