# Test harness only; the system under test is ./node.nix.
# Run the driver outside the Nix sandbox so the guest reaches PyPI, npm and Flathub. A suite of
# its own, so that the downloads neither hold up nor slow down the desktop suite's checks.
{
  name = "nuxos-cases";
  nodes.machine = ./node.nix;
  extraPythonPackages = p: [ p.pillow ];
  # The cases download from Flathub, PyPI and others into a fresh VM; with a slow Flathub
  # (~600 kB/s in desktop7) the run outlasts the driver's default hour.
  globalTimeout = 4 * 3600;
  # QMPSession.send is annotated dict[str, str]; input-send-event needs nested lists.
  skipTypeCheck = true;
  testScript = builtins.readFile ./common.py + builtins.readFile ./setup.py + builtins.readFile ./predicates.py
    + builtins.readFile ./cases.py;
}
