#ifndef ZAPSHARE_WIFI_DIRECT_CHANNEL_H_
#define ZAPSHARE_WIFI_DIRECT_CHANNEL_H_

#include <flutter/binary_messenger.h>

// Registers the "zapshare/wifidirect" MethodChannel (Windows Wi-Fi Direct group owner, WinRT).
void RegisterWifiDirectChannel(flutter::BinaryMessenger* messenger);
void ShutdownWifiDirectChannel();

#endif  // ZAPSHARE_WIFI_DIRECT_CHANNEL_H_
