"""One QEMU guest under OVMF: start it, type and click, run commands in it, stop it."""
import base64
import itertools
import json
import os
import shutil
import signal
import socket
import subprocess
import time

MEMORY = 4  # GiB. The installer's minimum is 3.
W, H = 1920, 1080

PLAIN = {" ": "spc", "-": "minus", "=": "equal", "[": "bracket_left", "]": "bracket_right",
         ";": "semicolon", "'": "apostrophe", "`": "grave_accent", "\\": "backslash",
         ",": "comma", ".": "dot", "/": "slash", "\n": "ret"}
SHIFTED = dict(zip('_+{}:"~|<>?!@#$%^&*()', "minus equal bracket_left bracket_right semicolon apostrophe "
                   "grave_accent backslash comma dot slash 1 2 3 4 5 6 7 8 9 0".split()))
# The same key positions, row by row, unshifted and shifted, on US QWERTY and on Dvorak.
US = "`1234567890-=" "qwertyuiop[]\\" "asdfghjkl;'" "zxcvbnm,./" "~!@#$%^&*()_+" "QWERTYUIOP{}|" 'ASDFGHJKL:"' "ZXCVBNM<>?"
DVORAK = "`1234567890[]" "',.pyfgcrl/=\\" "aoeuidhtns-" ";qjkxbmwvz" "~!@#$%^&*(){}" '"<>PYFGCRL?+|' "AOEUIDHTNS_" ":QJKXBMWVZ"
# Character wanted -> the US character on the key that produces it.
LAYOUTS = {"us": {}, "de": {"-": "/", "y": "z", "z": "y"}, "dvorak": dict(zip(DVORAK, US))}

# Runs in an installed system, which has no guest agent: a root shell on a virtio port, and a
# line on the serial port when the initrd asks for the passphrase. systemd reads them as
# credentials from the kernel command line, and systemd-boot takes extra arguments for that
# from SMBIOS, so nothing on the installed disk changes. The kernel allows 2048 characters.
# read fails while the host isn't connected, so the shell then tries again instead of ending.
CREDENTIALS = {
    "systemd.extra-unit.vmp.path": "[Unit]\nDefaultDependencies=no\nConditionPathExists=/etc/initrd-release\n[Path]\nPathExistsGlob=/run/systemd/ask-password/ask.*",
    "systemd.extra-unit.vmp.service": "[Unit]\nDefaultDependencies=no\n[Service]\nType=oneshot\nRemainAfterExit=yes\nExecStart=/bin/sh -c 'echo passphrase-prompt >/dev/ttyS0'",
    "systemd.unit-dropin.sysinit.target": "[Unit]\nWants=vmp.path",
    "systemd.extra-unit.vms.service": "[Service]\nExecStart=/run/current-system/sw/bin/bash -l /run/credentials/@system/vms",
    "systemd.unit-dropin.multi-user.target": "[Unit]\nWants=vms.service",
    "vms": """exec 3<>/dev/virtio-ports/vmtest
while :; do
read -ru3 l || { sleep 1; continue; }
o=$(base64 -d <<<"$l" | bash -l 2>/run/vms); r=$?
echo "$r $(base64 -w0 <<<"$o") $(base64 -w0 </run/vms)" >&3
done""",
}


class Failed(Exception):
    """A scenario's failure, with a message for its verdict."""


def until(what, test, timeout, every=0.2):
    """Poll test() until it returns something true, and return that."""
    end = time.monotonic() + timeout
    while not (got := test()):
        if time.monotonic() > end:
            raise Failed(f"no {what} after {timeout} s")
        time.sleep(every)
    return got


class VM:
    def __init__(self, work, name, disks, iso=None, gl=False, incoming=None, writes=1, net="user", plain=False):
        """disks are raw images, attached as NVMe drives in order. iso is attached as a
        USB stick, booted first; what the guest writes to it goes to an overlay. gl gives the guest a virgl GPU, which Niri
        needs and a saved state can't hold. incoming is a state that save() wrote; disks are
        plugged in after it is loaded. net is QEMU's network, or None for no network card. In it,
        10.0.2.100 is the build host's stand-in for GitHub (test/github.py).
        writes is how many GiB of disk image it may write, for $VM_GATE: a command that is run
        with the memory in GiB, the disk space in GiB and then the VM's own command, and starts
        that once the host has room. plain gives a gl guest a GPU without 3D, because virtio's
        driver refuses to hibernate with it. Niri draws nothing there."""
        self.work, self.gl, self.keymap, self.shots = f"{work}/{name}", gl, LAYOUTS["us"], 0
        shutil.rmtree(self.work, ignore_errors=True)
        os.makedirs(self.work)
        # OVMF's variables stay with the disks, so the boot entry an install writes is there
        # at the next boot. A saved state brings its own.
        self.vars = f"{work}/vars.fd"
        if incoming or not os.path.exists(self.vars):
            shutil.copyfile(f"{incoming}/vars.fd" if incoming else f"{os.environ['OVMF']}/FV/OVMF_VARS.fd", self.vars)
        disk_args = [self._disk(i, d) for i, d in enumerate(disks)]
        args = ["qemu-system-x86_64", "-enable-kvm", "-machine", "q35", "-cpu", "host", "-smp", "8", "-m", str(MEMORY * 1024), "-pidfile", f"{self.work}/qemu.pid",
                "-drive", f"if=pflash,format=raw,readonly=on,file={os.environ['OVMF']}/FV/OVMF_CODE.fd",
                "-drive", f"if=pflash,format=raw,file={self.vars}",
                "-device", "qemu-xhci,id=xhci", "-device", "usb-tablet", "-device", "usb-kbd",
                *(["-netdev", f"{net},id=net,guestfwd=tcp:10.0.2.100:443-cmd:nc 127.0.0.1 8443", "-device", "virtio-net-pci,netdev=net,id=nic"] if net else ["-nic", "none"]),
                "-device", "virtio-serial",
                "-chardev", f"socket,path={self.work}/qga.sock,server=on,wait=off,id=qga",
                "-device", "virtserialport,chardev=qga,name=org.qemu.guest_agent.0",
                "-chardev", f"socket,path={self.work}/shell.sock,server=on,wait=off,id=shell",
                "-device", "virtserialport,chardev=shell,name=vmtest",
                "-vga", "none", "-vnc", "127.0.0.1:20,to=99", "-monitor", "none",
                "-serial", f"file:{self.work}/serial.log",
                "-qmp", f"unix:{self.work}/qmp.sock,server=on,wait=off",
                # QEMU hangs in GL teardown after a guest powers off, so stop() ends it.
                "-action", "shutdown=pause"]
        for i in range(3):
            args += ["-device", f"pcie-root-port,id=port{i},chassis={i + 1}"]
        if gl:
            if plain:
                # QEMU starts with the chipset's watchdog on, and a resume winds it back to 2.4 s, so
                # it would reset the guest before Linux feeds it again. Real firmware halts it.
                args += ["-device", "VGA", "-display", "none", "-global", "ICH9-LPC.noreboot=true"]
            else:
                args += ["-device", f"virtio-vga-gl,xres={W},yres={H}", "-display", "egl-headless,rendernode=/dev/dri/renderD128"]
            args += ["-audiodev", "none,id=snd", "-device", "ich9-intel-hda", "-device", "hda-output,audiodev=snd"]
            extra = " ".join(f"systemd.set_credential_binary={k}:{base64.b64encode(v.encode()).decode()}" for k, v in CREDENTIALS.items())
            args += ["-smbios", f"type=11,value=io.systemd.boot.kernel-cmdline-extra={extra}"]
        else:
            args += ["-device", f"virtio-vga,xres={W},yres={H}", "-display", "none"]
        if iso:
            subprocess.run(["qemu-img", "create", "-q", "-f", "qcow2", "-F", "qcow2" if incoming else "raw", "-b", iso, f"{self.work}/live.qcow2"], check=True)
            args += ["-drive", f"if=none,id=live,format=qcow2,cache=unsafe,file={self.work}/live.qcow2",
                     "-device", "usb-storage,drive=live,removable=on,bootindex=0"]
        if incoming:
            args += ["-incoming", "defer"]
        else:
            for blockdev, device in disk_args:
                args += ["-blockdev", json.dumps(blockdev), "-device", json.dumps(device)]
        env = os.environ | {"DISPLAY": ":none", "GBM_BACKENDS_PATH": f"{os.environ['MESA']}/lib/gbm",
                            "LIBGL_DRIVERS_PATH": f"{os.environ['MESA']}/lib/dri",
                            "__EGL_VENDOR_LIBRARY_FILENAMES": f"{os.environ['MESA']}/share/glvnd/egl_vendor.d/50_mesa.json"}
        # The guest dies with this program, so a crash here leaves none behind.
        args = ["setpriv", "--pdeathsig", "KILL", *args]
        if gate := os.environ.get("VM_GATE"):
            args = ["setpriv", "--pdeathsig", "KILL", gate, str(MEMORY), str(writes), *args]
        with open(f"{self.work}/qemu.log", "w") as log:
            self.qemu = subprocess.Popen(args, env=env, stdout=log, stderr=log, stdin=subprocess.DEVNULL)
        try:
            self._connect(disk_args, incoming)
        except BaseException:
            self.kill()
            raise

    def _connect(self, disk_args, incoming):
        until("QMP socket", lambda: os.path.exists(f"{self.work}/qmp.sock") or self.qemu.poll() is not None, 4 * 3600, 0.05)
        self.started = time.monotonic()
        if self.qemu.poll() is not None:
            with open(f"{self.work}/qemu.log") as f:
                raise Failed(f"QEMU exited: {f.read()}")
        s = socket.socket(socket.AF_UNIX)
        s.connect(f"{self.work}/qmp.sock")
        self.q = s.makefile("rw")
        self.q.readline()
        self.qmp("qmp_capabilities")
        self.vnc = int(self.qmp("query-vnc")["service"]) - 5900
        if incoming:
            self.qmp("migrate-set-capabilities", capabilities=[{"capability": "mapped-ram", "state": True}])
            self.qmp("migrate-incoming", uri=f"file:{incoming}/state")
            until("restored state", lambda: self.qmp("query-migrate").get("status") == "completed", 300, 0.05)
            self.qmp("cont")
            for blockdev, device in disk_args:
                self.qmp("blockdev-add", **blockdev)
                self.qmp("device_add", **device)

    @staticmethod
    def _disk(i, img):
        # Flushes only guard against the host crashing, and cost an install minutes.
        return ({"driver": "qcow2" if img.endswith(".qcow2") else "raw", "node-name": f"disk{i}", "cache": {"no-flush": True}, "discard": "unmap",
                 "file": {"driver": "file", "filename": img, "cache": {"no-flush": True}, "discard": "unmap"}},
                {"driver": "nvme", "id": f"nvme{i}", "serial": f"DISK{i}", "drive": f"disk{i}", "bus": f"port{i}", "bootindex": i + 1})

    def qmp(self, cmd, **args):
        self.q.write(json.dumps({"execute": cmd, "arguments": args}) + "\n")
        self.q.flush()
        while True:  # skip events until the reply
            reply = json.loads(self.q.readline())
            if "error" in reply:
                raise Failed(f"{cmd}: {reply['error']['desc']}")
            if "return" in reply:
                return reply["return"]

    def save(self, state):
        """Write the running guest and its USB stick to the directory state, for
        VM(incoming=state), and end it."""
        self.qmp("migrate-set-capabilities", capabilities=[{"capability": "mapped-ram", "state": True}])
        self.qmp("stop")
        self.qmp("migrate", uri=f"file:{state}/state")
        until("saved state", lambda: self.qmp("query-migrate").get("status") == "completed", 600)  # a busy disk writes these 3 GB slowly
        self.kill()
        shutil.move(self.vars, f"{state}/vars.fd")
        shutil.move(f"{self.work}/live.qcow2", state)

    def stop(self):
        """Power the guest off cleanly and end QEMU."""
        if self.qemu.poll() is None and self.qmp("query-status")["status"] == "running":
            # Not the power button, which Niri takes for suspend. Delayed, to let this return.
            (self.shell if self.gl else self.sh)("systemd-run --on-active=0.5 systemctl poweroff")
            until("power-off", lambda: self.qmp("query-status")["status"] == "shutdown", 600)  # it writes out what it holds first
        self.kill()

    def kill(self):
        if self.qemu.poll() is None:
            try:
                with open(f"{self.work}/qemu.pid") as f:
                    os.kill(int(f.read()), signal.SIGKILL)
            except FileNotFoundError:  # still waiting at the gate
                self.qemu.kill()
            self.qemu.wait()

    # Input. QEMU sends physical keys, which the guest reads through its own keymap. With
    # keymap set to a layout, text is typed as that layout's typist would, so it arrives as
    # intended only if the guest uses the layout too.
    def press(self, *names):
        self.qmp("send-key", keys=[{"type": "qcode", "data": n} for n in names], **{"hold-time": 20})
        time.sleep(0.05)

    def type(self, text):
        for ch in text:
            ch = self.keymap.get(ch, ch)
            if ch in SHIFTED or ch.isupper():
                self.press("shift", SHIFTED.get(ch, ch.lower()))
            else:
                self.press(PLAIN.get(ch, ch))

    def click(self, x, y):
        pos = [{"type": "abs", "data": {"axis": a, "value": round(v / size * 32767)}} for a, v, size in (("x", x, W), ("y", y, H))]
        self.qmp("input-send-event", events=pos)
        for down in (True, False):
            time.sleep(0.05)
            self.qmp("input-send-event", events=[{"type": "btn", "data": {"down": down, "button": "left"}}])

    def shot(self, name):
        self.shots += 1
        subprocess.run(["gvnccapture", f"127.0.0.1:{self.vnc}", f"{self.work}/{self.shots:02d}-{name}.png"], capture_output=True)

    # Commands. sh() is for the live system, through its QEMU guest agent; shell() for an
    # installed one, through CREDENTIALS. Both run as root and return (exit status, output).
    def _agent(self, cmd, **args):
        with socket.socket(socket.AF_UNIX) as s:
            s.settimeout(120)  # luksFormat and a busy host can stall the guest
            s.connect(f"{self.work}/qga.sock")
            f = s.makefile("rw")
            token = time.monotonic_ns() % 2**31
            f.write(json.dumps({"execute": "guest-sync", "arguments": {"id": token}}) + "\n")
            f.flush()
            while json.loads(f.readline()).get("return") != token:  # stale replies
                pass
            f.write(json.dumps({"execute": cmd, "arguments": args}) + "\n")
            f.flush()
            reply = json.loads(f.readline())
        if "error" in reply:
            raise Failed(f"guest agent: {reply['error']}")
        return reply["return"]

    def wait_agent(self, timeout=300):
        def ping():
            try:
                return self._agent("guest-ping") == {}
            except (OSError, ValueError):
                return False
        until("guest agent", ping, timeout, 0.5)

    def sh(self, script, stdin="", timeout=300):
        pid = self._agent("guest-exec", path="/run/current-system/sw/bin/bash", arg=["-c", script], **{
            "capture-output": True, "input-data": base64.b64encode(stdin.encode()).decode(),
            "env": ["PATH=/run/wrappers/bin:/run/current-system/sw/bin", "HOME=/root"]})["pid"]
        st = until(f"end of: {script}", lambda: (s := self._agent("guest-exec-status", pid=pid))["exited"] and s, timeout, 0.05)
        out = b"".join(base64.b64decode(st.get(k, "")) for k in ("out-data", "err-data"))
        return st.get("exitcode", 128), out.decode(errors="replace")

    def shell(self, script, timeout=300):
        if not hasattr(self, "_shell"):
            self._shell = socket.socket(socket.AF_UNIX)
            self._shell.connect(f"{self.work}/shell.sock")
        self._shell.settimeout(timeout)
        self._shell.sendall(base64.b64encode(script.encode()) + b"\n")
        line = b""
        try:
            while not line.endswith(b"\n"):
                line += self._receive()
        except TimeoutError:
            raise Failed(f"no answer from the installed system after {timeout} s: {script.splitlines()[0]}")
        rc, out, err = (line.decode().rstrip("\n").split(" ") + ["", ""])[:3]
        return int(rc), base64.b64decode(out).decode(errors="replace") + base64.b64decode(err).decode(errors="replace")

    def _receive(self):
        got = self._shell.recv(65536)
        if not got:  # and it would be empty again at once, forever
            raise Failed("the guest closed its shell")
        return got

    def reconnect(self, timeout=300):
        """Wait for the shell() of a system that resumes from hibernation. What is sent while the
        resume replaces the running kernel is lost, and the resumed system answers only on a
        connection made since. So this asks anew until the latest question is answered. On a busy
        host an answer can take longer than 3 s. It then comes on a later connection, which this
        keeps, because it works."""
        end = time.monotonic() + timeout
        for n in itertools.count():
            self._shell = socket.socket(socket.AF_UNIX)
            self._shell.connect(f"{self.work}/shell.sock")
            self._shell.settimeout(3)
            self._shell.sendall(b"\n" + base64.b64encode(f"echo {n}".encode()) + b"\n")
            want, got = base64.b64encode(f"{n}\n".encode()), b""
            try:
                while want not in got or not got.endswith(b"\n"):
                    got += self._receive()
                    self._shell.settimeout(max(1, end - time.monotonic()))
                return
            except (TimeoutError, Failed):
                self._shell.close()
                time.sleep(0.5)
            if time.monotonic() > end:
                raise Failed(f"no answer from the resumed system after {timeout} s")
