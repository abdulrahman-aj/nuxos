// draws-in-hardware /dev/dri/cardN: succeeds if Mesa has a driver for the card. It is Niri's own
// test (Smithay's EGLDevice::is_software), so where this fails Niri's screen would stay black.
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <fcntl.h>
#include <gbm.h>
#include <string.h>

int main(int argc, char **argv) {
    int fd = argc == 2 ? open(argv[1], O_RDWR | O_CLOEXEC) : -1;
    struct gbm_device *gbm = fd < 0 ? NULL : gbm_create_device(fd);
    if (!gbm) return 1;
    EGLDisplay display = eglGetPlatformDisplay(EGL_PLATFORM_GBM_KHR, gbm, NULL);
    if (display == EGL_NO_DISPLAY || !eglInitialize(display, NULL, NULL)) return 1;
    PFNEGLQUERYDISPLAYATTRIBEXTPROC attrib = (void *)eglGetProcAddress("eglQueryDisplayAttribEXT");
    PFNEGLQUERYDEVICESTRINGEXTPROC string = (void *)eglGetProcAddress("eglQueryDeviceStringEXT");
    EGLAttrib device;
    if (!attrib || !string || !attrib(display, EGL_DEVICE_EXT, &device)) return 1;
    const char *extensions = string((EGLDeviceEXT)device, EGL_EXTENSIONS);
    return !extensions || strstr(extensions, "EGL_MESA_device_software") != NULL;
}
