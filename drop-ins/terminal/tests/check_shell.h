#include <pwd.h>

static inline struct passwd *check_user(uid_t who) {
    struct passwd *me = getpwuid(who);
    if (me) {
        me->pw_shell = (char *)CHECK_SHELL;
    }
    return me;
}
#define getpwuid check_user
