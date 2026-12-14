#ifndef ZAPSHARE_MEDIA_THUMB_CHANNEL_H_
#define ZAPSHARE_MEDIA_THUMB_CHANNEL_H_

#include <flutter/binary_messenger.h>

// Registers the "zapshare/thumb" MethodChannel: video frame / album-art thumbnails via the Windows shell.
void RegisterMediaThumbChannel(flutter::BinaryMessenger* messenger);
void ShutdownMediaThumbChannel();

#endif  // ZAPSHARE_MEDIA_THUMB_CHANNEL_H_
