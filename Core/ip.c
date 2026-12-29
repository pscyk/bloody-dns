// Use the system parser so address rules match the native network stack.
#include <arpa/inet.h>
#include <string.h>
#include <stdint.h>

uint64_t roam_ip(const uint8_t *p, size_t len, uint8_t *out, size_t size) {
    char text[INET6_ADDRSTRLEN];
    if (!len || len >= sizeof text || size < sizeof text || memchr(p, 0, len) || memchr(p, '%', len)) return 0;
    memcpy(text, p, len);
    text[len] = 0;
    int family = strchr(text, ':') ? AF_INET6 : AF_INET;
    struct in6_addr bytes = {0};
    if (inet_pton(family, text, &bytes) != 1 ||
        !inet_ntop(family, &bytes, (char *)out, (socklen_t)size)) return 0;
    return strlen((const char *)out);
}
