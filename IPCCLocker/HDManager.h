//
//  HDManager.h
//  IPCCLocker
//
//  File operations layered on top of the hotd0g sandbox escape.
//  The process stays mobile(501): everything here runs through normal POSIX
//  syscalls once the sandbox extension for Carrier Bundles has been consumed.
//

#ifndef HDManager_h
#define HDManager_h

#import <Foundation/Foundation.h>

NSDictionary *hd_bootstrap(NSString *root);

NSDictionary *hd_list_extended(NSString *path);
NSDictionary *hd_stat_full(NSString *path);

NSDictionary *hd_mkdir(NSString *path, int mode);
NSDictionary *hd_write_file(NSString *path, NSData *data, int mode);
NSDictionary *hd_delete_path(NSString *path);
NSDictionary *hd_rename(NSString *src, NSString *dst);
NSDictionary *hd_copy_path(NSString *src, NSString *dst);

NSDictionary *hd_chmod_path(NSString *path, int mode);
NSDictionary *hd_chflags_path(NSString *path, unsigned int flags, BOOL set);
NSDictionary *hd_set_mode_tree(NSString *path, int dirMode, int fileMode, BOOL recursive);
NSDictionary *hd_set_flags_tree(NSString *path, unsigned int flags, BOOL set, BOOL recursive);

#endif /* HDManager_h */
