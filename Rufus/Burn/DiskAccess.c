#include "DiskAccess.h"

#include <Security/Authorization.h>
#include <Security/AuthorizationTags.h>
#include <errno.h>
#include <fcntl.h>
#include <spawn.h>
#include <stdio.h>
#include <string.h>
#include <sys/disk.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

int64_t DiskByteCount(const char *path) {
    int file = open(path, O_RDONLY);
    if (file < 0) return 0;
    int64_t bytes = DiskDescriptorByteCount(file);
    close(file);
    return bytes;
}

int64_t DiskDescriptorByteCount(int file) {
    uint64_t count = 0;
    uint32_t size = 0;
    int failed = ioctl(file, DKIOCGETBLOCKCOUNT, &count) || ioctl(file, DKIOCGETBLOCKSIZE, &size);
    return failed ? 0 : (int64_t)(count * size);
}

/// `authopen` adalah alat bawaan macOS yang membuka satu file dengan izin pengguna, lalu
/// menyerahkan file yang sudah terbuka lewat stdout. Aplikasi ini sendiri tidak pernah menjadi root.
static int openWithPermission(const char *path, int mode, const AuthorizationExternalForm *form) {
    int output[2], input[2];
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, output) != 0) return DiskOpenDenied;
    if (pipe(input) != 0) { close(output[0]); close(output[1]); return DiskOpenDenied; }

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, input[0], STDIN_FILENO);
    posix_spawn_file_actions_adddup2(&actions, output[1], STDOUT_FILENO);
    posix_spawn_file_actions_addclose(&actions, output[0]);
    posix_spawn_file_actions_addclose(&actions, input[1]);
    char flags[8];
    snprintf(flags, sizeof flags, "%d", mode);
    char *arguments[] = { "/usr/libexec/authopen", "-stdoutpipe", "-extauth", "-o", flags, (char *)path, NULL };
    pid_t child = 0;
    int failed = posix_spawn(&child, arguments[0], &actions, NULL, arguments, environ);
    posix_spawn_file_actions_destroy(&actions);
    close(input[0]);
    close(output[1]);

    int file = DiskOpenDenied;
    if (!failed) {
        ssize_t sent = write(input[1], form->bytes, sizeof form->bytes);
        close(input[1]);
        char byte[16], control[CMSG_SPACE(sizeof(int))];
        struct iovec part = { .iov_base = byte, .iov_len = sizeof byte };
        struct msghdr message = { .msg_iov = &part, .msg_iovlen = 1, .msg_control = control, .msg_controllen = sizeof control };
        ssize_t got;
        do { got = recvmsg(output[0], &message, 0); } while (got < 0 && errno == EINTR);
        struct cmsghdr *header = got > 0 && sent == sizeof form->bytes ? CMSG_FIRSTHDR(&message) : NULL;
        if (header && header->cmsg_level == SOL_SOCKET && header->cmsg_type == SCM_RIGHTS) {
            memcpy(&file, CMSG_DATA(header), sizeof file);
        }
        int status = 0;
        while (waitpid(child, &status, 0) < 0 && errno == EINTR) {}
    } else {
        close(input[1]);
    }
    close(output[0]);
    return file;
}

static int openDevice(const char *path, int mode, const char *rightPrefix, const char *prompt) {
    int file = open(path, mode);
    if (file >= 0) return file;

    char right[256];
    snprintf(right, sizeof right, "%s%s", rightPrefix, path);
    AuthorizationItem item = { .name = right };
    AuthorizationRights rights = { .count = 1, .items = &item };
    AuthorizationItem text = { .name = kAuthorizationEnvironmentPrompt, .valueLength = strlen(prompt), .value = (void *)prompt };
    AuthorizationEnvironment environment = { .count = 1, .items = &text };
    AuthorizationFlags flags = kAuthorizationFlagInteractionAllowed | kAuthorizationFlagExtendRights | kAuthorizationFlagPreAuthorize;
    AuthorizationRef permission = NULL;
    if (AuthorizationCreate(&rights, &environment, flags, &permission) != errAuthorizationSuccess) return DiskOpenCancelled;

    AuthorizationExternalForm form;
    file = AuthorizationMakeExternalForm(permission, &form) == errAuthorizationSuccess
        ? openWithPermission(path, mode, &form) : DiskOpenDenied;
    AuthorizationFree(permission, kAuthorizationFlagDefaults);
    return file;
}

int DiskOpen(const char *path, const char *prompt) {
    return openDevice(path, O_RDWR, "sys.openfile.readwrite.", prompt);
}

int DiskOpenRead(const char *path, const char *prompt) {
    return openDevice(path, O_RDONLY, "sys.openfile.readonly.", prompt);
}

int DiskFlush(int file) {
    int synced = fsync(file);
    return ioctl(file, DKIOCSYNCHRONIZECACHE) == 0 || synced == 0;
}
