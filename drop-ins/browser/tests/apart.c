#include <spawn.h>
#include <stdio.h>

extern char **environ;
int responsibility_spawnattrs_setdisclaim(posix_spawnattr_t *attr, int disclaim);

int main(int argc, char **argv) {
    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    if (argc < 2 || responsibility_spawnattrs_setdisclaim(&attr, 1) != 0) {
        return 2;
    }
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETEXEC);
    posix_spawn(NULL, argv[1], NULL, &attr, argv + 1, environ);
    perror(argv[1]);
    return 1;
}
