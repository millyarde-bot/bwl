// A zero-length Unix seqpacket can deliver rights even though recvmsg returns 0.
#include <assert.h>
#include <dirent.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

extern int64_t bwl_scm_recv(int32_t, uint8_t *, size_t, int32_t *, size_t, uint64_t *);

static int fd_count(void) {
    DIR *dir = opendir("/proc/self/fd");
    assert(dir);
    int count = 0;
    while (readdir(dir)) ++count;
    assert(closedir(dir) == 0);
    return count;
}

int main(void) {
    int pair[2];
    assert(socketpair(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0, pair) == 0);
    union { struct cmsghdr align; unsigned char data[CMSG_SPACE(sizeof(int))]; } control = {0};
    struct msghdr msg = { .msg_control = control.data, .msg_controllen = sizeof(control.data) };
    struct cmsghdr *c = CMSG_FIRSTHDR(&msg);
    c->cmsg_level = SOL_SOCKET;
    c->cmsg_type = SCM_RIGHTS;
    c->cmsg_len = CMSG_LEN(sizeof(int));
    memcpy(CMSG_DATA(c), &pair[0], sizeof(int));

    const int before = fd_count();
    assert(sendmsg(pair[0], &msg, 0) == 0);
    uint8_t byte;
    int32_t received = -1;
    uint64_t count = 1;
    assert(bwl_scm_recv(pair[1], &byte, 1, &received, 1, &count) == 0);
    assert(count == 0 && received == -1);
    const int delta = fd_count() - before;
    printf("empty SOCK_SEQPACKET + SCM_RIGHTS: /proc/self/fd delta %d\n", delta);
    close(pair[0]);
    close(pair[1]);
    return delta != 0;
}
