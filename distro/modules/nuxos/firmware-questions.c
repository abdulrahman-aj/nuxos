// How fwupdmgr reads its answers when nuxos.sh runs it. By itself it takes Enter, Ctrl+D and a closed
// terminal for a yes to new firmware. This stands in for the readline library's function, which it calls.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <signal.h>
#include <string.h>
#include <termios.h>

char *readline(const char *prompt)
{
    char *(*ask)(const char *) = dlsym(RTLD_NEXT, "readline");
    tcflush(0, TCIFLUSH); // what was typed before the question is no answer to it
    // fwupdmgr's own handler would act on Ctrl+C only after an answer.
    sighandler_t handler = signal(SIGINT, SIG_DFL);
    char *answer = ask(prompt);
    signal(SIGINT, handler);
    if (!answer)
        return strdup("n");
    return *answer ? answer : strdup("?"); // fwupdmgr then asks for Y or N
}
