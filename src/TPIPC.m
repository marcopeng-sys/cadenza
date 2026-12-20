#import "TPIPC.h"
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/stat.h>
#include <unistd.h>
#include <errno.h>
#include <string.h>

enum { kMaxMessage = 16 * 1024 * 1024 };

static BOOL TPReadAll(int fd, void *buf, size_t n) {
    uint8_t *p = (uint8_t *)buf;
    while (n > 0) {
        ssize_t r = read(fd, p, n);
        if (r < 0 && errno == EINTR) continue;
        if (r <= 0) return NO;
        p += r;
        n -= (size_t)r;
    }
    return YES;
}

static BOOL TPWriteAll(int fd, const void *buf, size_t n) {
    const uint8_t *p = (const uint8_t *)buf;
    while (n > 0) {
        ssize_t r = write(fd, p, n);
        if (r < 0 && errno == EINTR) continue;
        if (r <= 0) return NO;
        p += r;
        n -= (size_t)r;
    }
    return YES;
}

static BOOL TPSendDict(int fd, NSDictionary *d) {
    NSData *data = [NSPropertyListSerialization dataFromPropertyList:d
                                                              format:NSPropertyListBinaryFormat_v1_0
                                                    errorDescription:NULL];
    if (!data || [data length] > kMaxMessage) return NO;
    uint32_t len = htonl((uint32_t)[data length]);
    return TPWriteAll(fd, &len, 4) && TPWriteAll(fd, [data bytes], [data length]);
}

static NSDictionary *TPRecvDict(int fd) {
    uint32_t len = 0;
    if (!TPReadAll(fd, &len, 4)) return nil;
    len = ntohl(len);
    if (len == 0 || len > kMaxMessage) return nil;
    void *buf = malloc(len);
    if (!buf) return nil;
    NSDictionary *d = nil;
    if (TPReadAll(fd, buf, len)) {
        NSData *data = [NSData dataWithBytesNoCopy:buf length:len freeWhenDone:YES];
        id obj = [NSPropertyListSerialization propertyListFromData:data
                                                  mutabilityOption:NSPropertyListImmutable
                                                            format:NULL errorDescription:NULL];
        if ([obj isKindOfClass:[NSDictionary class]]) d = obj;
    } else {
        free(buf);
    }
    return d;
}

static void TPSetTimeouts(int fd, NSTimeInterval t) {
    struct timeval tv;
    tv.tv_sec = (long)t;
    tv.tv_usec = (int)((t - (long)t) * 1000000);
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
}

NSDictionary *TPIPCRequest(NSDictionary *request, NSTimeInterval timeout) {
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return nil;
    TPSetTimeouts(fd, timeout);
    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    strncpy(addr.sun_path, TP_IPC_SOCKET_PATH, sizeof(addr.sun_path) - 1);
    addr.sun_len = (uint8_t)sizeof(addr);
    NSDictionary *reply = nil;
    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) == 0 && TPSendDict(fd, request))
        reply = TPRecvDict(fd);
    close(fd);
    return reply;
}

#pragma mark - server

@interface TPIPCCall : NSObject {
@public
    NSDictionary *request;
    NSDictionary *response;
}
@end
@implementation TPIPCCall
- (void)dealloc { [request release]; [response release]; [super dealloc]; }
@end

@implementation TPIPCServer

- (id)initWithHandler:(id<TPIPCHandler>)h {
    if ((self = [super init])) handler = h;
    return self;
}

- (BOOL)start {
    unlink(TP_IPC_SOCKET_PATH);
    listenFD = socket(AF_UNIX, SOCK_STREAM, 0);
    if (listenFD < 0) return NO;
    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    strncpy(addr.sun_path, TP_IPC_SOCKET_PATH, sizeof(addr.sun_path) - 1);
    addr.sun_len = (uint8_t)sizeof(addr);
    if (bind(listenFD, (struct sockaddr *)&addr, sizeof(addr)) != 0) { close(listenFD); return NO; }
    chmod(TP_IPC_SOCKET_PATH, TP_IPC_SOCKET_PERMISSIONS);
    if (listen(listenFD, 8) != 0) { close(listenFD); return NO; }
    [NSThread detachNewThreadSelector:@selector(serve) toTarget:self withObject:nil];
    return YES;
}

- (void)runCall:(TPIPCCall *)call {
    call->response = [[handler handleCommand:call->request] retain];
}

- (void)serve {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    for (;;) {
        int c = accept(listenFD, NULL, NULL);
        if (c < 0) {
            if (errno == EINTR) continue;
            [NSThread sleepForTimeInterval:0.5];
            continue;
        }
        NSAutoreleasePool *inner = [[NSAutoreleasePool alloc] init];
        TPSetTimeouts(c, 3.0);
        NSDictionary *req = TPRecvDict(c);
        if (req) {
            TPIPCCall *call = [[[TPIPCCall alloc] init] autorelease];
            call->request = [req retain];
            [self performSelectorOnMainThread:@selector(runCall:) withObject:call waitUntilDone:YES];
            NSDictionary *resp = call->response ? call->response
                                                : [NSDictionary dictionaryWithObject:[NSNumber numberWithBool:NO] forKey:@"ok"];
            TPSendDict(c, resp);
        }
        close(c);
        [inner drain];
    }
    [pool drain];
}
@end
