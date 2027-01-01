// Gives the cover of what is playing. Some apps, such as Spotify, hand it over only when asked, and macOS answers only its own tools.
// So The AiThing has /usr/bin/perl load this small library. It writes the picture to standard output, or nothing.
#import <Foundation/Foundation.h>
#import <objc/message.h>

__attribute__((visibility("default"))) void aithing_cover(void *perl, void *sub) {
  @autoreleasepool {
    [[NSBundle bundleWithPath:@"/System/Library/PrivateFrameworks/MediaRemote.framework"] load];
    Class R = NSClassFromString(@"MRNowPlayingRequest");
    SEL path = NSSelectorFromString(@"localNowPlayingPlayerPath"), init = NSSelectorFromString(@"initWithPlayerPath:");
    SEL ask = NSSelectorFromString(@"requestNowPlayingItemArtworkOnQueue:completion:"), picture = NSSelectorFromString(@"imageData");
    if (![R respondsToSelector:path] || ![R instancesRespondToSelector:init] || ![R instancesRespondToSelector:ask]) return;
    id player = ((id (*)(id, SEL))objc_msgSend)(R, path);
    if (!player) return;
    id request = ((id (*)(id, SEL, id))objc_msgSend)([R alloc], init, player);
    __block NSData *d = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    ((void (*)(id, SEL, id, id))objc_msgSend)(request, ask, dispatch_get_global_queue(0, 0), ^(id art, NSError *e) {
      if ([art respondsToSelector:picture]) d = ((id (*)(id, SEL))objc_msgSend)(art, picture);
      dispatch_semaphore_signal(done);
    });
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC)) == 0 && [d isKindOfClass:NSData.class])
      [NSFileHandle.fileHandleWithStandardOutput writeData:d];
  }
}
