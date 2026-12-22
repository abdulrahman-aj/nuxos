# Source on a non-NixOS host so nixpkgs QEMU finds a GL driver for virgl (nixGL-style).
# Arg 1: nixpkgs mesa output path.
export __EGL_VENDOR_LIBRARY_FILENAMES=$1/share/glvnd/egl_vendor.d/50_mesa.json
export GBM_BACKENDS_PATH=$1/lib/gbm
export LIBGL_DRIVERS_PATH=$1/lib/dri
# The driver adds -nographic, which conflicts with -display, unless it sees a display.
export DISPLAY=:none
