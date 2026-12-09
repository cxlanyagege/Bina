#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pwd.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>

enum {
    Changed = 20,
    MoveFailed = 21,
    CheckLocations = 22,
};

static bool parse_number(const char *text, uint64_t *value) {
    if (*text == '\0' || strspn(text, "0123456789") != strlen(text)) return false;
    errno = 0;
    *value = strtoull(text, NULL, 10);
    return errno == 0;
}

static bool application_name(const char *name) {
    size_t length = strlen(name);
    return length > 4 && length <= NAME_MAX && !strchr(name, '/')
        && strcasecmp(name + length - 4, ".app") == 0;
}

static bool application_parent(const char *path) {
    char resolved[PATH_MAX];
    return realpath(path, resolved) != NULL && strcmp(path, resolved) == 0
        && (strcmp(path, "/Applications") == 0 || strncmp(path, "/Applications/", sizeof("/Applications/") - 1) == 0);
}

static bool matches_application(const struct stat *file, const uint64_t identity[4]) {
    return S_ISDIR(file->st_mode) && file->st_uid == 0
        && (uint64_t)file->st_dev == identity[0] && (uint64_t)file->st_ino == identity[1]
        && (uint64_t)file->st_birthtimespec.tv_sec == identity[2]
        && (uint64_t)file->st_birthtimespec.tv_nsec == identity[3];
}

static int move_application(
    int source_directory, const char *source, int trash_directory, const char *alternate, const uint64_t identity[4]
) {
    const char *destinations[] = { source, alternate };
    for (size_t index = 0; index < 2; index++) {
        struct stat item;
        if (fstatat(source_directory, source, &item, AT_SYMLINK_NOFOLLOW) != 0 || !matches_application(&item, identity)) {
            return Changed;
        }
        const char *destination = destinations[index];
        if (renameatx_np(source_directory, source, trash_directory, destination, RENAME_EXCL) != 0) {
            if (errno == EEXIST) continue;
            return MoveFailed;
        }
        if (fstatat(trash_directory, destination, &item, AT_SYMLINK_NOFOLLOW) != 0 || !matches_application(&item, identity)) {
            // A concurrent replacement must not be reported as the reviewed app. Restore it if the source is vacant.
            return renameatx_np(trash_directory, destination, source_directory, source, RENAME_EXCL) == 0
                ? Changed : CheckLocations;
        }
        puts(index == 0 ? "original" : "alternate");
        return EXIT_SUCCESS;
    }
    return MoveFailed;
}

int main(int argc, const char *argv[]) {
    // The only operation is a same-volume move of one reviewed root-owned bundle into the user's Trash.
    if (argc != 11 || geteuid() != 0 || !application_parent(argv[2])
        || !application_name(argv[3]) || !application_name(argv[4])) return MoveFailed;

    uint64_t user;
    uint64_t identity[4];
    if (!parse_number(argv[1], &user) || user == 0 || user > UINT32_MAX) return MoveFailed;
    for (size_t index = 0; index < 4; index++) {
        if (!parse_number(argv[5 + index], &identity[index])) return MoveFailed;
    }

    const struct passwd *account = getpwuid((uid_t)user);
    char home[PATH_MAX];
    char trash[PATH_MAX];
    if (account == NULL || realpath(account->pw_dir, home) == NULL) return MoveFailed;
    int length = snprintf(trash, sizeof(trash), "%s/.Trash", home);
    if (length < 0 || (size_t)length >= sizeof(trash) || strcmp(trash, argv[9]) != 0) return MoveFailed;
    uint64_t trash_inode;
    if (!parse_number(argv[10], &trash_inode)) return MoveFailed;

    // Pin the destination without requesting access to list the user's Trash.
    int flags = O_SEARCH | O_NOFOLLOW_ANY | O_CLOEXEC;
    int from = open(argv[2], flags);
    int to = open(trash, flags);
    struct stat directory;
    int result = MoveFailed;
    if (from >= 0 && to >= 0 && fstat(to, &directory) == 0 && directory.st_uid == (uid_t)user
        && (uint64_t)directory.st_dev == identity[0] && (uint64_t)directory.st_ino == trash_inode) {
        result = move_application(from, argv[3], to, argv[4], identity);
    }
    if (from >= 0) close(from);
    if (to >= 0) close(to);
    return result;
}
