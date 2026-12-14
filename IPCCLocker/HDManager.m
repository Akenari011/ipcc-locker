//
//  HDManager.m
//  IPCCLocker
//
//  Posix file management + permission/lock primitives on top of the hotd0g
//  sandbox escape. No root: every call runs as mobile(501), so chmod/chflags
//  only succeed on objects owned by mobile.
//

#import "HDManager.h"
#import "Hotd0gShim.h"

#import <dirent.h>
#import <errno.h>
#import <fcntl.h>
#import <grp.h>
#import <limits.h>
#import <pwd.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#import <sys/stat.h>
#import <sys/types.h>
#import <unistd.h>

#ifndef UF_NODUMP
#define UF_NODUMP 0x00000001
#endif
#ifndef UF_IMMUTABLE
#define UF_IMMUTABLE 0x00000002
#endif
#ifndef UF_APPEND
#define UF_APPEND 0x00000004
#endif
#ifndef UF_OPAQUE
#define UF_OPAQUE 0x00000008
#endif
#ifndef UF_COMPRESSED
#define UF_COMPRESSED 0x00000020
#endif
#ifndef UF_HIDDEN
#define UF_HIDDEN 0x00008000
#endif
#ifndef SF_IMMUTABLE
#define SF_IMMUTABLE 0x00020000
#endif
#ifndef SF_APPEND
#define SF_APPEND 0x00040000
#endif

#pragma mark - formatting helpers

static NSString *HDModeString(mode_t m) {
    char s[11];
    switch (m & S_IFMT) {
        case S_IFDIR:  s[0] = 'd'; break;
        case S_IFLNK:  s[0] = 'l'; break;
        case S_IFREG:  s[0] = '-'; break;
        case S_IFSOCK: s[0] = 's'; break;
        case S_IFIFO:  s[0] = 'p'; break;
        case S_IFCHR:  s[0] = 'c'; break;
        case S_IFBLK:  s[0] = 'b'; break;
        default:       s[0] = '?'; break;
    }
    const char *rwx = "rwxrwxrwx";
    for (int i = 0; i < 9; i++) s[i + 1] = (m & (1 << (8 - i))) ? rwx[i] : '-';
    if (m & S_ISUID) s[3] = (m & S_IXUSR) ? 's' : 'S';
    if (m & S_ISGID) s[6] = (m & S_IXGRP) ? 's' : 'S';
    if (m & S_ISVTX) s[9] = (m & S_IXOTH) ? 't' : 'T';
    s[10] = 0;
    return @(s);
}

static NSString *HDFlagsString(uint32_t f) {
    NSMutableArray *parts = [NSMutableArray array];
    if (f & UF_NODUMP)     [parts addObject:@"nodump"];
    if (f & UF_IMMUTABLE)  [parts addObject:@"uchg"];
    if (f & UF_APPEND)     [parts addObject:@"uappnd"];
    if (f & UF_OPAQUE)     [parts addObject:@"opaque"];
    if (f & UF_COMPRESSED) [parts addObject:@"compressed"];
    if (f & UF_HIDDEN)     [parts addObject:@"hidden"];
    if (f & SF_IMMUTABLE)  [parts addObject:@"schg"];
    if (f & SF_APPEND)     [parts addObject:@"sappnd"];
    return parts.count ? [parts componentsJoinedByString:@","] : @"-";
}

static NSString *HDOwnerName(uid_t uid) {
    struct passwd *pw = getpwuid(uid);
    if (pw && pw->pw_name) return @(pw->pw_name);
    return [NSString stringWithFormat:@"%u", (unsigned)uid];
}

static NSString *HDGroupName(gid_t gid) {
    struct group *gr = getgrgid(gid);
    if (gr && gr->gr_name) return @(gr->gr_name);
    return [NSString stringWithFormat:@"%u", (unsigned)gid];
}

static void HDRecordError(int *firstErr, NSString **firstPath, NSString *path, int e) {
    if (firstErr && *firstErr == 0) {
        *firstErr = e ? e : EIO;
        if (firstPath) *firstPath = path ?: @"";
    }
}

#pragma mark - listing

NSDictionary *hd_list_extended(NSString *path) {
    const char *p = path.fileSystemRepresentation;
    DIR *d = p ? opendir(p) : NULL;
    if (!d) return @{ @"ok": @NO, @"errno": @(p ? errno : EINVAL), @"entries": @[] };

    NSMutableArray *out = [NSMutableArray array];
    struct dirent *e;
    int readError = 0;
    for (;;) {
        errno = 0;
        e = readdir(d);
        if (!e) { readError = errno; break; }
        if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue;
        NSString *name = @(e->d_name);
        if (!name) continue;
        NSString *full = [path isEqualToString:@"/"]
            ? [@"/" stringByAppendingString:name]
            : [path stringByAppendingPathComponent:name];

        struct stat st;
        BOOL have = (lstat(full.fileSystemRepresentation, &st) == 0);
        BOOL isLink = have && S_ISLNK(st.st_mode);
        BOOL isDir = have && S_ISDIR(st.st_mode);
        NSString *linkTarget = @"";
        BOOL linkIsDir = NO;
        if (isLink) {
            char buf[PATH_MAX];
            ssize_t n = readlink(full.fileSystemRepresentation, buf, sizeof(buf) - 1);
            if (n > 0) { buf[n] = 0; linkTarget = @(buf); }
            struct stat ts;
            if (stat(full.fileSystemRepresentation, &ts) == 0) linkIsDir = S_ISDIR(ts.st_mode);
        }
        uint32_t flags = have ? (uint32_t)st.st_flags : 0;
        [out addObject:@{
            @"name": name,
            @"path": full,
            @"isDir": @(isDir),
            @"isLink": @(isLink),
            @"linkTarget": linkTarget,
            @"linkIsDir": @(linkIsDir),
            @"size": @(have ? (unsigned long long)st.st_size : 0),
            @"mode": @(have ? (unsigned)st.st_mode : 0),
            @"modeString": have ? HDModeString(st.st_mode) : @"??????????",
            @"octal": have ? [NSString stringWithFormat:@"%04o", (unsigned)(st.st_mode & 07777)] : @"????",
            @"uid": @(have ? (unsigned)st.st_uid : 0),
            @"gid": @(have ? (unsigned)st.st_gid : 0),
            @"mtime": @(have ? (double)st.st_mtimespec.tv_sec : 0),
            @"flags": @(flags),
            @"flagsString": have ? HDFlagsString(flags) : @"-",
            @"readable": @(full.fileSystemRepresentation && access(full.fileSystemRepresentation, R_OK) == 0),
            @"writable": @(full.fileSystemRepresentation && access(full.fileSystemRepresentation, W_OK) == 0),
            @"statted": @(have),
        }];
    }
    closedir(d);

    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        BOOL da = [a[@"isDir"] boolValue] || [a[@"linkIsDir"] boolValue];
        BOOL db = [b[@"isDir"] boolValue] || [b[@"linkIsDir"] boolValue];
        if (da != db) return da ? NSOrderedAscending : NSOrderedDescending;
        return [a[@"name"] localizedStandardCompare:b[@"name"]];
    }];

    return @{ @"ok": @(readError == 0), @"errno": @(readError), @"entries": out };
}

#pragma mark - stat

NSDictionary *hd_stat_full(NSString *path) {
    const char *p = path.fileSystemRepresentation;
    struct stat st;
    if (!p || lstat(p, &st) != 0) {
        int e = p ? errno : EINVAL;
        return @{ @"ok": @NO, @"exists": @NO, @"errno": @(e),
                  @"processUid": @(geteuid()), @"processGid": @(getegid()) };
    }

    BOOL isLink = S_ISLNK(st.st_mode);
    NSString *linkTarget = @"";
    BOOL linkIsDir = NO;
    if (isLink) {
        char buf[PATH_MAX];
        ssize_t n = readlink(p, buf, sizeof(buf) - 1);
        if (n > 0) { buf[n] = 0; linkTarget = @(buf); }
        struct stat ts;
        if (stat(p, &ts) == 0) linkIsDir = S_ISDIR(ts.st_mode);
    }

    uint32_t flags = (uint32_t)st.st_flags;
    uid_t me = geteuid();
    return @{
        @"ok": @YES,
        @"exists": @YES,
        @"errno": @0,
        @"isDir": @(S_ISDIR(st.st_mode)),
        @"isLink": @(isLink),
        @"isReg": @(S_ISREG(st.st_mode)),
        @"linkTarget": linkTarget,
        @"linkIsDir": @(linkIsDir),
        @"size": @((unsigned long long)st.st_size),
        @"mode": @((unsigned)st.st_mode),
        @"modeString": HDModeString(st.st_mode),
        @"octal": [NSString stringWithFormat:@"%04o", (unsigned)(st.st_mode & 07777)],
        @"uid": @((unsigned)st.st_uid),
        @"gid": @((unsigned)st.st_gid),
        @"owner": HDOwnerName(st.st_uid),
        @"group": HDGroupName(st.st_gid),
        @"mtime": @((double)st.st_mtimespec.tv_sec),
        @"ctime": @((double)st.st_ctimespec.tv_sec),
        @"flags": @(flags),
        @"flagsString": HDFlagsString(flags),
        @"inode": @((unsigned long long)st.st_ino),
        @"nlink": @((unsigned)st.st_nlink),
        @"readable": @(access(p, R_OK) == 0),
        @"writable": @(access(p, W_OK) == 0),
        @"executable": @(access(p, X_OK) == 0),
        @"canChmod": @(me == 0 || me == st.st_uid),
        @"processUid": @((unsigned)me),
        @"processGid": @((unsigned)getegid()),
    };
}

#pragma mark - bootstrap / grant

static int HDCountEntries(NSString *path) {
    DIR *d = opendir(path.fileSystemRepresentation);
    if (!d) return -1;
    int n = 0;
    struct dirent *e;
    while ((e = readdir(d))) {
        if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue;
        n++;
    }
    closedir(d);
    return n;
}

NSDictionary *hd_bootstrap(NSString *root) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    out[@"root"] = root ?: @"";

    NSDictionary *conn = hd_connect();
    out[@"connect"] = conn ?: @{};
    if (![conn[@"ok"] boolValue]) {
        out[@"ok"] = @NO;
        out[@"error"] = conn[@"error"] ?: @"无法连接 VoiceShortcuts.xpc";
        return out;
    }

    // 1) inode route straight on Carrier Bundles (LocalStorage fid=<inode>)
    NSDictionary *direct = hd_fid_grant(root);
    out[@"grantDirect"] = direct ?: @{};

    int count = HDCountEntries(root);
    if (count < 0) {
        // 2) fallback: grant /private/var/mobile/Library as a subtree, then walk down
        NSDictionary *lib = hd_fid_grant(@"/private/var/mobile/Library");
        out[@"grantLibrary"] = lib ?: @{};
        count = HDCountEntries(root);
    }

    NSDictionary *st = hd_status(root);
    out[@"status"] = st ?: @{};
    out[@"entryCount"] = @(count);
    out[@"ok"] = @(count >= 0);
    if (count < 0) {
        out[@"error"] = [NSString stringWithFormat:@"目录仍不可访问，errno=%@",
                         st[@"errnoValue"] ?: @(-1)];
    }
    return out;
}

#pragma mark - mkdir / write

NSDictionary *hd_mkdir(NSString *path, int mode) {
    mode_t m = (mode_t)(mode & 07777);
    if (mkdir(path.fileSystemRepresentation, m) != 0)
        return @{ @"ok": @NO, @"errno": @(errno) };
    chmod(path.fileSystemRepresentation, m);   // undo umask
    return @{ @"ok": @YES, @"errno": @0 };
}

NSDictionary *hd_write_file(NSString *path, NSData *data, int mode) {
    const char *p = path.fileSystemRepresentation;
    struct stat st;
    BOOL existed = (lstat(p, &st) == 0);
    if (existed && S_ISDIR(st.st_mode))
        return @{ @"ok": @NO, @"errno": @(EISDIR), @"bytesWritten": @0, @"created": @NO };
    if (existed && S_ISLNK(st.st_mode)) {
        struct stat ts;
        if (stat(p, &ts) == 0 && S_ISDIR(ts.st_mode))
            return @{ @"ok": @NO, @"errno": @(EISDIR), @"bytesWritten": @0, @"created": @NO };
    }

    int flags = O_WRONLY | (existed ? O_TRUNC : (O_CREAT | O_EXCL));
    mode_t createMode = (mode_t)((mode ? mode : 0644) & 07777);
    int fd = open(p, flags, createMode);
    if (fd < 0)
        return @{ @"ok": @NO, @"errno": @(errno), @"bytesWritten": @0, @"created": @NO };

    const uint8_t *bytes = data.bytes;
    NSUInteger total = data.length, off = 0;
    int werr = 0;
    while (off < total) {
        ssize_t n = write(fd, bytes + off, total - off);
        if (n < 0) {
            if (errno == EINTR) continue;
            werr = errno;
            break;
        }
        off += (NSUInteger)n;
    }
    if (werr == 0) fsync(fd);
    int cerr = (close(fd) != 0) ? errno : 0;
    if (werr == 0) werr = cerr;
    if (werr == 0 && !existed) chmod(p, createMode);   // undo umask for new files

    return @{ @"ok": @(werr == 0), @"errno": @(werr), @"bytesWritten": @(off),
              @"created": @(!existed) };
}

#pragma mark - delete

static void HDDeleteRec(NSString *path, NSUInteger *removed, NSString **firstPath, int *firstErr) {
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) != 0) {
        HDRecordError(firstErr, firstPath, path, errno);
        return;
    }
    if (S_ISDIR(st.st_mode)) {
        DIR *d = opendir(path.fileSystemRepresentation);
        if (d) {
            struct dirent *e;
            while ((e = readdir(d))) {
                if (e->d_name[0] == '.' &&
                    (e->d_name[1] == 0 || (e->d_name[1] == '.' && e->d_name[2] == 0))) continue;
                NSString *child = [path stringByAppendingPathComponent:@(e->d_name)];
                HDDeleteRec(child, removed, firstPath, firstErr);
            }
            closedir(d);
        } else {
            HDRecordError(firstErr, firstPath, path, errno);
        }
        if (rmdir(path.fileSystemRepresentation) == 0) (*removed)++;
        else HDRecordError(firstErr, firstPath, path, errno);
    } else {
        if (unlink(path.fileSystemRepresentation) == 0) (*removed)++;
        else HDRecordError(firstErr, firstPath, path, errno);
    }
}

NSDictionary *hd_delete_path(NSString *path) {
    NSUInteger removed = 0;
    NSString *firstPath = @"";
    int firstErr = 0;
    HDDeleteRec(path, &removed, &firstPath, &firstErr);
    return @{ @"ok": @(firstErr == 0), @"errno": @(firstErr), @"removed": @(removed),
              @"failedPath": firstPath ?: @"" };
}

#pragma mark - rename / copy

NSDictionary *hd_rename(NSString *src, NSString *dst) {
    struct stat st;
    if (lstat(dst.fileSystemRepresentation, &st) == 0)
        return @{ @"ok": @NO, @"errno": @(EEXIST) };
    if (rename(src.fileSystemRepresentation, dst.fileSystemRepresentation) != 0)
        return @{ @"ok": @NO, @"errno": @(errno) };
    return @{ @"ok": @YES, @"errno": @0 };
}

static void HDCopyRec(NSString *src, NSString *dst, NSUInteger *files, NSUInteger *dirs,
                      NSString **firstPath, int *firstErr) {
    struct stat st;
    if (lstat(src.fileSystemRepresentation, &st) != 0) {
        HDRecordError(firstErr, firstPath, src, errno);
        return;
    }

    if (S_ISLNK(st.st_mode)) {
        char buf[PATH_MAX];
        ssize_t n = readlink(src.fileSystemRepresentation, buf, sizeof(buf) - 1);
        if (n < 0 || n >= (ssize_t)sizeof(buf)) {
            HDRecordError(firstErr, firstPath, src, errno ? errno : ENAMETOOLONG);
            return;
        }
        buf[n] = 0;
        if (symlink(buf, dst.fileSystemRepresentation) != 0)
            HDRecordError(firstErr, firstPath, dst, errno);
        return;
    }

    if (S_ISDIR(st.st_mode)) {
        if (mkdir(dst.fileSystemRepresentation, 0700) != 0) {
            HDRecordError(firstErr, firstPath, dst, errno);
            return;
        }
        (*dirs)++;
        DIR *d = opendir(src.fileSystemRepresentation);
        if (!d) {
            HDRecordError(firstErr, firstPath, src, errno);
            return;
        }
        struct dirent *e;
        while ((e = readdir(d))) {
            if (e->d_name[0] == '.' &&
                (e->d_name[1] == 0 || (e->d_name[1] == '.' && e->d_name[2] == 0))) continue;
            NSString *s = [src stringByAppendingPathComponent:@(e->d_name)];
            NSString *t = [dst stringByAppendingPathComponent:@(e->d_name)];
            HDCopyRec(s, t, files, dirs, firstPath, firstErr);
        }
        closedir(d);
        chmod(dst.fileSystemRepresentation, st.st_mode & 07777);
        return;
    }

    if (S_ISREG(st.st_mode)) {
        int in = open(src.fileSystemRepresentation, O_RDONLY);
        if (in < 0) { HDRecordError(firstErr, firstPath, src, errno); return; }
        int out = open(dst.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL,
                       (mode_t)(st.st_mode & 07777));
        if (out < 0) {
            int e = errno;
            close(in);
            HDRecordError(firstErr, firstPath, dst, e);
            return;
        }
        uint8_t buf[65536];
        int failed = 0;
        for (;;) {
            ssize_t n = read(in, buf, sizeof(buf));
            if (n < 0) { if (errno == EINTR) continue; failed = errno; break; }
            if (n == 0) break;
            ssize_t off = 0;
            while (off < n) {
                ssize_t w = write(out, buf + off, (size_t)(n - off));
                if (w < 0) { if (errno == EINTR) continue; failed = errno; break; }
                off += w;
            }
            if (failed) break;
        }
        close(in);
        if (failed == 0) { fchmod(out, st.st_mode & 07777); (*files)++; }
        close(out);
        if (failed) HDRecordError(firstErr, firstPath, dst, failed);
        return;
    }

    HDRecordError(firstErr, firstPath, src, EINVAL);
}

NSDictionary *hd_copy_path(NSString *src, NSString *dst) {
    struct stat st;
    if (lstat(dst.fileSystemRepresentation, &st) == 0)
        return @{ @"ok": @NO, @"errno": @(EEXIST) };
    NSUInteger files = 0, dirs = 0;
    NSString *firstPath = @"";
    int firstErr = 0;
    HDCopyRec(src, dst, &files, &dirs, &firstPath, &firstErr);
    return @{ @"ok": @(firstErr == 0), @"errno": @(firstErr), @"files": @(files),
              @"dirs": @(dirs), @"failedPath": firstPath ?: @"" };
}

#pragma mark - chmod / chflags

NSDictionary *hd_chmod_path(NSString *path, int mode) {
    mode_t m = (mode_t)(mode & 07777);
    if (chmod(path.fileSystemRepresentation, m) != 0)
        return @{ @"ok": @NO, @"errno": @(errno) };

    struct stat st;
    NSString *modeString = @"";
    if (lstat(path.fileSystemRepresentation, &st) == 0)
        modeString = HDModeString(st.st_mode);
    return @{ @"ok": @YES, @"errno": @0, @"modeString": modeString,
              @"octal": [NSString stringWithFormat:@"%04o", (unsigned)m] };
}

NSDictionary *hd_chflags_path(NSString *path, unsigned int flags, BOOL set) {
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) != 0)
        return @{ @"ok": @NO, @"errno": @(errno) };

    uint32_t before = (uint32_t)st.st_flags;
    uint32_t after = set ? (before | flags) : (before & ~flags);

    if (chflags(path.fileSystemRepresentation, after) != 0)
        return @{ @"ok": @NO, @"errno": @(errno), @"flagsBefore": @(before),
                  @"flagsAfter": @(before), @"flagsString": HDFlagsString(before) };

    uint32_t now = after;
    if (lstat(path.fileSystemRepresentation, &st) == 0) now = (uint32_t)st.st_flags;
    return @{ @"ok": @YES, @"errno": @0, @"flagsBefore": @(before),
              @"flagsAfter": @(now), @"flagsString": HDFlagsString(now) };
}

static void HDChmodTree(NSString *path, mode_t dirMode, mode_t fileMode, BOOL recursive,
                        NSUInteger *changed, NSUInteger *failed, NSUInteger *skipped,
                        NSString **firstPath, int *firstErr) {
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) != 0) {
        (*failed)++;
        HDRecordError(firstErr, firstPath, path, errno);
        return;
    }
    if (S_ISLNK(st.st_mode)) { (*skipped)++; return; }

    if (S_ISDIR(st.st_mode)) {
        if (recursive) {
            DIR *d = opendir(path.fileSystemRepresentation);
            if (d) {
                struct dirent *e;
                while ((e = readdir(d))) {
                    if (e->d_name[0] == '.' &&
                        (e->d_name[1] == 0 || (e->d_name[1] == '.' && e->d_name[2] == 0))) continue;
                    NSString *child = [path stringByAppendingPathComponent:@(e->d_name)];
                    HDChmodTree(child, dirMode, fileMode, recursive,
                                changed, failed, skipped, firstPath, firstErr);
                }
                closedir(d);
            } else {
                (*failed)++;
                HDRecordError(firstErr, firstPath, path, errno);
            }
        }
        if (chmod(path.fileSystemRepresentation, dirMode) == 0) (*changed)++;
        else {
            (*failed)++;
            HDRecordError(firstErr, firstPath, path, errno);
        }
    } else if (S_ISREG(st.st_mode)) {
        if (chmod(path.fileSystemRepresentation, fileMode) == 0) (*changed)++;
        else {
            (*failed)++;
            HDRecordError(firstErr, firstPath, path, errno);
        }
    } else {
        (*skipped)++;
    }
}

/// Applies dirMode to directories and fileMode to regular files.
/// recursive == NO touches only `path` itself. Symlinks are skipped.
NSDictionary *hd_set_mode_tree(NSString *path, int dirMode, int fileMode, BOOL recursive) {
    NSUInteger changed = 0, failed = 0, skipped = 0;
    NSString *firstPath = @"";
    int firstErr = 0;
    HDChmodTree(path, (mode_t)(dirMode & 07777), (mode_t)(fileMode & 07777), recursive,
                &changed, &failed, &skipped, &firstPath, &firstErr);
    return @{ @"ok": @(failed == 0 && changed > 0), @"errno": @(firstErr),
              @"changed": @(changed), @"failed": @(failed), @"skipped": @(skipped),
              @"firstFailedPath": firstPath ?: @"" };
}

static void HDChflagsTree(NSString *path, unsigned int flags, BOOL set, BOOL recursive,
                          NSUInteger *changed, NSUInteger *failed, NSUInteger *skipped,
                          NSString **firstPath, int *firstErr) {
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) != 0) {
        (*failed)++;
        HDRecordError(firstErr, firstPath, path, errno);
        return;
    }
    if (S_ISLNK(st.st_mode)) { (*skipped)++; return; }

    BOOL isDir = S_ISDIR(st.st_mode);
    uint32_t before = (uint32_t)st.st_flags;
    uint32_t target = set ? (before | flags) : (before & ~flags);

    // When clearing, clear the parent first so a locked directory cannot get in the way.
    // When setting, lock children first and the directory last.
    if (!set || !isDir) {
        if (chflags(path.fileSystemRepresentation, target) == 0) (*changed)++;
        else {
            (*failed)++;
            HDRecordError(firstErr, firstPath, path, errno);
        }
    }

    if (isDir && recursive) {
        DIR *d = opendir(path.fileSystemRepresentation);
        if (d) {
            struct dirent *e;
            while ((e = readdir(d))) {
                if (e->d_name[0] == '.' &&
                    (e->d_name[1] == 0 || (e->d_name[1] == '.' && e->d_name[2] == 0))) continue;
                NSString *child = [path stringByAppendingPathComponent:@(e->d_name)];
                HDChflagsTree(child, flags, set, recursive,
                              changed, failed, skipped, firstPath, firstErr);
            }
            closedir(d);
        } else {
            (*failed)++;
            HDRecordError(firstErr, firstPath, path, errno);
        }
    }

    if (set && isDir) {
        if (chflags(path.fileSystemRepresentation, target) == 0) (*changed)++;
        else {
            (*failed)++;
            HDRecordError(firstErr, firstPath, path, errno);
        }
    }
}

NSDictionary *hd_set_flags_tree(NSString *path, unsigned int flags, BOOL set, BOOL recursive) {
    NSUInteger changed = 0, failed = 0, skipped = 0;
    NSString *firstPath = @"";
    int firstErr = 0;
    HDChflagsTree(path, flags, set, recursive, &changed, &failed, &skipped, &firstPath, &firstErr);
    return @{ @"ok": @(failed == 0 && changed > 0), @"errno": @(firstErr),
              @"changed": @(changed), @"failed": @(failed), @"skipped": @(skipped),
              @"firstFailedPath": firstPath ?: @"" };
}
