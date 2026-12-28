#include <dlfcn.h>
#include <libproc.h>
#include <stdio.h>
#include <sys/resource.h>
#include <time.h>
#include <unistd.h>
#include "../blood/mac/claret_abi.h"

int main(int argc, char **argv) {
    if (argc != 2) return 2;
    uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (lib == NULL) {
        fprintf(stderr, "%s\n", dlerror());
        return 1;
    }
    bc_ui_api_fn_t get = (bc_ui_api_fn_t)dlsym(lib, "bc_ui_api");
    const bc_ui_api_t *api = get != NULL ? get(BC_UI_ABI_VERSION) : NULL;
    if (api == NULL) {
        fprintf(stderr, "the library does not match claret_abi.h version %d\n", BC_UI_ABI_VERSION);
        return 1;
    }
    double load_ms = (double)(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1e6;
    const uint8_t none[] = "none";
    api->apply_config(none, 4, 0, 0, 0, 0, 0, none, 0, 640, 0);
    start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    int32_t rc = api->init(0);
    double init_ms = (double)(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1e6;
    struct rusage_info_v4 use = {0};
    int measured = proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&use);
    api->shutdown();
    if (rc != 0 || measured != 0) {
        fprintf(stderr, "startup returned %d, memory reading returned %d\n", rc, measured);
        return 1;
    }
    printf("{\"load_ms\": %.3f, \"init_ms\": %.3f, \"footprint_mib\": %.3f}\n", load_ms, init_ms, (double)use.ri_phys_footprint / 1048576.0);
    return 0;
}
