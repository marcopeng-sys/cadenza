// tempod - background player service. Launched by launchd (see layout/Library/LaunchDaemons),
// owns the audio engines so music keeps playing after the Tempo app is closed.
#import <Foundation/Foundation.h>
#import "TPPlayerCore.h"
#import "TPIPC.h"
#include <signal.h>
#include <sys/stat.h>

int main(int argc, char *argv[]) {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    signal(SIGPIPE, SIG_IGN);
#if TP_MARCO_STANDALONE
    umask(0077);
#endif
    TPPlayerCore *core = [[TPPlayerCore alloc] init];
    TPIPCServer *server = [[TPIPCServer alloc] initWithHandler:core];
    if (![server start]) {
        NSLog(@"tempod: cannot create %s", TP_IPC_SOCKET_PATH);
        return 1;
    }
    NSLog(@"tempod: ready");
    // keep the main run loop alive: it runs the engines, session callbacks and IPC commands
    [[NSRunLoop currentRunLoop] addPort:[NSMachPort port] forMode:NSDefaultRunLoopMode];
    [[NSRunLoop currentRunLoop] run];
    [pool release];
    return 0;
}
