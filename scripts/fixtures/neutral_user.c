// Answers getpwuid with a neutral user name, so the converter doesn't stamp the real one into fixtures.
#include <pwd.h>
#include <string.h>
#include <dlfcn.h>
static struct passwd neutral;
struct passwd *shim_getpwuid(uid_t uid) {
    struct passwd *real = getpwuid(uid);
    if (real) neutral = *real;
    neutral.pw_name = "DwgKit";
    neutral.pw_gecos = "DwgKit";
    return &neutral;
}
__attribute__((used)) static struct { const void *replacement; const void *original; } interposers[]
    __attribute__((section("__DATA,__interpose"))) = { { (const void *)shim_getpwuid, (const void *)getpwuid } };
