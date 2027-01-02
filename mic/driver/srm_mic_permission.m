#import <AVFoundation/AVFoundation.h>
#import <dispatch/dispatch.h>

// Returns 1 when this process may read microphone audio, otherwise 0.
int srm_request_microphone_access(void)
{
    AVAuthorizationStatus status = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
    if (status == AVAuthorizationStatusAuthorized) { return 1; }
    if (status == AVAuthorizationStatusDenied || status == AVAuthorizationStatusRestricted) { return 0; }

    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block int granted = 0;
    [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL allowed) {
        granted = allowed ? 1 : 0;
        dispatch_semaphore_signal(done);
    }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    return granted;
}
