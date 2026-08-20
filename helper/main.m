#import <Foundation/Foundation.h>
#import <notify.h>
#include <spawn.h>
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>
#include <string.h>

extern char **environ;

static NSString *CDDirectory(void) {
	return @"/var/mobile/Library/CyDelete";
}

static NSString *CDQueuePath(void) {
	return [CDDirectory() stringByAppendingPathComponent:@"queue.plist"];
}

static NSString *CDWorkPath(void) {
	return [CDDirectory() stringByAppendingPathComponent:@"queue.work.plist"];
}

static NSString *CDResultPath(void) {
	return [CDDirectory() stringByAppendingPathComponent:@"result.plist"];
}

static NSString *CDFindBinary(NSString *name) {
	NSMutableArray<NSString *> *roots = [NSMutableArray array];
	NSString *envRoot = NSProcessInfo.processInfo.environment[@"JB_ROOT_PATH"];
	if (envRoot.length > 0)
		[roots addObject:envRoot];
	[roots addObject:@"/var/jb"];
	[roots addObject:@""];

	NSArray<NSString *> *subs = @[ @"/usr/bin", @"/usr/sbin", @"/usr/local/bin", @"/bin" ];
	NSFileManager *fm = [NSFileManager defaultManager];
	for (NSString *root in roots) {
		for (NSString *sub in subs) {
			NSString *path = [[root stringByAppendingString:sub] stringByAppendingPathComponent:name];
			if ([fm isExecutableFileAtPath:path])
				return path;
		}
	}
	return nil;
}

static int CDRun(NSString *path, NSArray<NSString *> *args) {
	if (path.length == 0)
		return 127;

	NSMutableArray<NSString *> *all = [NSMutableArray arrayWithObject:path];
	if (args.count)
		[all addObjectsFromArray:args];

	NSUInteger count = all.count;
	char **argv = calloc(count + 1, sizeof(char *));
	if (!argv)
		return 1;
	for (NSUInteger i = 0; i < count; i++)
		argv[i] = strdup(all[i].fileSystemRepresentation);

	pid_t pid = 0;
	int err = posix_spawn(&pid, path.fileSystemRepresentation, NULL, NULL, argv, environ);
	for (NSUInteger i = 0; i < count; i++)
		free(argv[i]);
	free(argv);

	if (err != 0)
		return err;

	int status = 0;
	if (waitpid(pid, &status, 0) == -1)
		return 1;
	if (WIFEXITED(status))
		return WEXITSTATUS(status);
	return 1;
}

static BOOL CDValidPackageName(NSString *package) {
	if (package.length == 0 || package.length > 200)
		return NO;
	NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.+-"];
	return [[package stringByTrimmingCharactersInSet:allowed] length] == 0;
}

static void CDWriteResult(NSDictionary *result) {
	[[NSFileManager defaultManager] createDirectoryAtPath:CDDirectory()
			  withIntermediateDirectories:YES
					   attributes:@{ NSFilePosixPermissions: @0755 }
						error:nil];
	[result writeToFile:CDResultPath() atomically:YES];
	chown(CDResultPath().fileSystemRepresentation, 501, 501);
	notify_post("com.gymaxim.cydelete.done");
}

static void CDProcessQueue(void) {
	NSFileManager *fm = [NSFileManager defaultManager];
	NSString *queuePath = CDQueuePath();
	NSString *workPath = CDWorkPath();

	if (![fm fileExistsAtPath:queuePath] && ![fm fileExistsAtPath:workPath])
		return;

	if ([fm fileExistsAtPath:queuePath]) {
		[fm removeItemAtPath:workPath error:nil];
		if (![fm moveItemAtPath:queuePath toPath:workPath error:nil])
			return;
	}

	NSDictionary *job = [NSDictionary dictionaryWithContentsOfFile:workPath];
	[fm removeItemAtPath:workPath error:nil];
	if (![job isKindOfClass:[NSDictionary class]])
		return;

	NSString *command = job[@"command"];
	NSMutableDictionary *result = [@{ @"ok": @NO, @"command": command ?: @"" } mutableCopy];

	if ([command isEqualToString:@"respring"]) {
		NSString *sbreload = CDFindBinary(@"sbreload");
		int status = 1;
		if (sbreload)
			status = CDRun(sbreload, @[]);
		if (status != 0)
			status = CDRun(CDFindBinary(@"killall"), @[ @"-9", @"backboardd" ]);
		result[@"ok"] = @(status == 0);
		result[@"status"] = @(status);
	} else if ([command isEqualToString:@"uninstall"]) {
		NSString *package = job[@"package"];
		NSInteger pid = [job[@"pid"] integerValue];
		if (pid > 1)
			kill((pid_t)pid, SIGKILL);

		if (!CDValidPackageName(package)) {
			result[@"error"] = @"invalid package name";
		} else {
			NSString *dpkg = CDFindBinary(@"dpkg");
			if (!dpkg) {
				result[@"error"] = @"dpkg not found";
			} else {
				int status = CDRun(dpkg, @[ @"-r", package ]);
				result[@"ok"] = @(status == 0);
				result[@"status"] = @(status);
				if (status != 0)
					result[@"error"] = [NSString stringWithFormat:@"dpkg exited %d", status];
			}
		}
	} else {
		result[@"error"] = @"unknown command";
	}

	CDWriteResult(result);
}

int main(int argc, char *argv[]) {
	@autoreleasepool {
		BOOL once = NO;
		for (int i = 1; i < argc; i++) {
			if (strcmp(argv[i], "--once") == 0)
				once = YES;
		}

		if (once) {
			CDProcessQueue();
			return 0;
		}

		if ([[NSFileManager defaultManager] fileExistsAtPath:CDQueuePath()] ||
		    [[NSFileManager defaultManager] fileExistsAtPath:CDWorkPath()]) {
			CDProcessQueue();
		}

		int token = 0;
		notify_register_dispatch("com.gymaxim.cydelete.work", &token, dispatch_get_main_queue(), ^(int t) {
			CDProcessQueue();
		});
		dispatch_main();
	}
	return 0;
}
