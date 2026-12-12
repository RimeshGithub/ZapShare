// Windows Wi-Fi Direct for ZapShare (C++/WinRT).
//
// The receiver becomes an *autonomous Wi-Fi Direct group owner in legacy mode*: Windows advertises a
// Wi-Fi Direct group that other devices (Android phones, Windows PCs) can join like a normal Wi-Fi network
// using the SSID + passphrase shown in the QR code. No existing Wi-Fi, internet or Bluetooth is needed.
//
// All channel methods are synchronous (no cross-thread replies): WinRT events only update a small status
// struct and Dart polls "status". Methods:
//   isSupported           -> bool
//   startGroup {ssid,pass}-> {ok, error?}      (starts advertising; poll "status" until "started")
//   status                -> {state: created|started|stopped|aborted, error: string}
//   stopGroup             -> null
//   startHotspot {ssid,pass} -> {ok, error?}   (Windows Mobile Hotspot through C++/WinRT; poll hotspotStatus)
//   hotspotStatus         -> {state: idle|starting|on|error, error, ssid, pass}
//   stopHotspot           -> null

#include "wifi_direct_channel.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Security.Credentials.h>
#include <winrt/Windows.Devices.WiFiDirect.h>
#include <winrt/Windows.Networking.Connectivity.h>
#include <winrt/Windows.Networking.NetworkOperators.h>

#include <memory>
#include <mutex>
#include <string>

using flutter::EncodableMap;
using flutter::EncodableValue;
using namespace winrt;
using namespace Windows::Devices::WiFiDirect;
using namespace Windows::Security::Credentials;
using namespace Windows::Networking::Connectivity;
using namespace Windows::Networking::NetworkOperators;

namespace {

struct State {
  std::mutex m;
  std::string state = "stopped";
  std::string error;
};

State g_state;
WiFiDirectAdvertisementPublisher g_publisher{nullptr};
event_token g_token{};
std::unique_ptr<flutter::MethodChannel<EncodableValue>> g_channel;

std::string Utf8(const hstring& h) { return winrt::to_string(h); }

std::string ErrorText(WiFiDirectError e) {
  switch (e) {
    case WiFiDirectError::RadioNotAvailable:
      return "The Wi-Fi radio is off or not available. Turn Wi-Fi on and try again.";
    case WiFiDirectError::ResourceInUse:
      return "The Wi-Fi adapter is busy (Mobile hotspot or another Wi-Fi Direct session is using it).";
    default:
      return "Windows could not start Wi-Fi Direct.";
  }
}

std::string GetString(const EncodableMap* a, const char* k) {
  if (!a) return "";
  auto it = a->find(EncodableValue(k));
  if (it == a->end()) return "";
  if (auto s = std::get_if<std::string>(&it->second)) return *s;
  return "";
}

void StopPublisher() {
  if (g_publisher) {
    try {
      g_publisher.StatusChanged(g_token);
      g_publisher.Stop();
    } catch (...) {
    }
    g_publisher = nullptr;
  }
  std::lock_guard<std::mutex> l(g_state.m);
  g_state.state = "stopped";
  g_state.error.clear();
}

EncodableValue Fail(const std::string& msg) {
  return EncodableValue(EncodableMap{{EncodableValue("ok"), EncodableValue(false)},
                                     {EncodableValue("error"), EncodableValue(msg)}});
}

EncodableValue StartGroup(const std::string& ssid, const std::string& pass) {
  if (ssid.empty() || pass.size() < 8) return Fail("Invalid group name or password.");
  try {
    init_apartment(apartment_type::single_threaded);
  } catch (...) {
    // Already initialised by the Flutter runner.
  }
  StopPublisher();
  try {
    g_publisher = WiFiDirectAdvertisementPublisher();
    auto ad = g_publisher.Advertisement();
    ad.IsAutonomousGroupOwnerEnabled(true);
    ad.ListenStateDiscoverability(WiFiDirectAdvertisementListenStateDiscoverability::Normal);
    auto legacy = ad.LegacySettings();
    legacy.IsEnabled(true);
    legacy.Ssid(to_hstring(ssid));
    PasswordCredential cred;
    cred.Password(to_hstring(pass));
    legacy.Passphrase(cred);

    {
      std::lock_guard<std::mutex> l(g_state.m);
      g_state.state = "created";
      g_state.error.clear();
    }
    g_token = g_publisher.StatusChanged(
        [](WiFiDirectAdvertisementPublisher const&, WiFiDirectAdvertisementPublisherStatusChangedEventArgs const& args) {
          std::lock_guard<std::mutex> l(g_state.m);
          switch (args.Status()) {
            case WiFiDirectAdvertisementPublisherStatus::Started: g_state.state = "started"; break;
            case WiFiDirectAdvertisementPublisherStatus::Aborted:
              g_state.state = "aborted";
              g_state.error = ErrorText(args.Error());
              break;
            case WiFiDirectAdvertisementPublisherStatus::Stopped: g_state.state = "stopped"; break;
            default: break;
          }
        });
    g_publisher.Start();
    return EncodableValue(EncodableMap{{EncodableValue("ok"), EncodableValue(true)}});
  } catch (hresult_error const& e) {
    StopPublisher();
    return Fail("Wi-Fi Direct is not available on this PC: " + Utf8(e.message()));
  } catch (...) {
    StopPublisher();
    return Fail("Wi-Fi Direct is not available on this PC.");
  }
}

bool IsSupported() {
  try {
    WiFiDirectAdvertisementPublisher p;  // throws on systems without the WinRT type / driver support
    (void)p;
    return true;
  } catch (...) {
    return false;
  }
}


// ---------------------------------------------------------------- Mobile Hotspot (tethering)

struct HsState {
  std::mutex m;
  std::string state = "idle", error, ssid, pass;
};
HsState g_hs;
NetworkOperatorTetheringManager g_mgr{nullptr};

void HsSet(const char* st, const std::string& err = "") {
  std::lock_guard<std::mutex> l(g_hs.m);
  g_hs.state = st;
  g_hs.error = err;
}

void HsOn() {
  std::string ssid, pass;
  try {
    auto c = g_mgr.GetCurrentAccessPointConfiguration();
    ssid = Utf8(c.Ssid());
    pass = Utf8(c.Passphrase());
  } catch (...) {
  }
  std::lock_guard<std::mutex> l(g_hs.m);
  g_hs.state = "on";
  g_hs.error.clear();
  g_hs.ssid = ssid;
  g_hs.pass = pass;
}

std::string TetherErr(TetheringOperationStatus s, const hstring& extra) {
  switch (s) {
    case TetheringOperationStatus::WiFiDeviceOff:
      return "The Wi-Fi adapter is off. Turn Wi-Fi on and try again.";
    case TetheringOperationStatus::NetworkLimitedConnectivity:
      return "Windows says the connection it would share has limited connectivity.";
    case TetheringOperationStatus::OperationInProgress:
      return "Windows is already changing the hotspot state. Try again in a moment.";
    case TetheringOperationStatus::MobileBroadbandDeviceOff:
      return "The mobile broadband device is off.";
    default: {
      std::string e = "Windows could not start the Mobile Hotspot.";
      if (!extra.empty()) e += " " + Utf8(extra);
      return e;
    }
  }
}

void BeginStart() {
  try {
    g_mgr.StartTetheringAsync().Completed(
        [](Windows::Foundation::IAsyncOperation<NetworkOperatorTetheringOperationResult> const& op,
           Windows::Foundation::AsyncStatus st) {
          try {
            if (st == Windows::Foundation::AsyncStatus::Completed) {
              auto r = op.GetResults();
              if (r.Status() == TetheringOperationStatus::Success) {
                HsOn();
              } else {
                HsSet("error", TetherErr(r.Status(), r.AdditionalErrorMessage()));
              }
            } else {
              HsSet("error", "Windows could not start the Mobile Hotspot.");
            }
          } catch (hresult_error const& e) {
            HsSet("error", Utf8(e.message()));
          } catch (...) {
            HsSet("error", "Windows could not start the Mobile Hotspot.");
          }
        });
  } catch (hresult_error const& e) {
    HsSet("error", Utf8(e.message()));
  }
}

EncodableValue StartHotspot(const std::string& ssid, const std::string& pass) {
  try {
    init_apartment(apartment_type::single_threaded);
  } catch (...) {
  }
  try {
    auto profile = NetworkInformation::GetInternetConnectionProfile();
    if (!profile) {
      auto all = NetworkInformation::GetConnectionProfiles();
      if (all.Size() > 0) profile = all.GetAt(0);
    }
    if (!profile) {
      return Fail("Windows has no Wi-Fi or Ethernet connection to share. Connect to a network first.");
    }
    g_mgr = NetworkOperatorTetheringManager::CreateFromConnectionProfile(profile);
    if (g_mgr.TetheringOperationalState() == TetheringOperationalState::On) {
      HsOn();
      return EncodableValue(EncodableMap{{EncodableValue("ok"), EncodableValue(true)}});
    }
    HsSet("starting");
    NetworkOperatorTetheringAccessPointConfiguration cfg;
    cfg.Ssid(to_hstring(ssid));
    cfg.Passphrase(to_hstring(pass));
    try {
      // 2.4 GHz is joinable by every phone; Windows' default ("any") often picks 5 GHz, which some phones/regions can't join.
      if (cfg.IsBandSupported(TetheringWiFiBand::TwoPointFourGigahertz)) cfg.Band(TetheringWiFiBand::TwoPointFourGigahertz);
    } catch (...) {
    }
    // Apply our name/password, then start (if configuring is refused Windows' saved settings are used).
    g_mgr.ConfigureAccessPointAsync(cfg).Completed(
        [](Windows::Foundation::IAsyncAction const&, Windows::Foundation::AsyncStatus) { BeginStart(); });
    return EncodableValue(EncodableMap{{EncodableValue("ok"), EncodableValue(true)}});
  } catch (hresult_error const& e) {
    HsSet("error", Utf8(e.message()));
    return Fail("Windows refused the hotspot request: " + Utf8(e.message()));
  } catch (...) {
    return Fail("Windows refused the hotspot request.");
  }
}

void StopHotspot() {
  try {
    if (g_mgr && g_mgr.TetheringOperationalState() == TetheringOperationalState::On) {
      g_mgr.StopTetheringAsync();
    }
  } catch (...) {
  }
  HsSet("idle");
}

}  // namespace

void RegisterWifiDirectChannel(flutter::BinaryMessenger* messenger) {
  g_channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "zapshare/wifidirect", &flutter::StandardMethodCodec::GetInstance());
  g_channel->SetMethodCallHandler(
      [](const flutter::MethodCall<EncodableValue>& call, std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        const auto& name = call.method_name();
        if (name == "isSupported") {
          result->Success(EncodableValue(IsSupported()));
        } else if (name == "startGroup") {
          const auto* args = std::get_if<EncodableMap>(call.arguments());
          result->Success(StartGroup(GetString(args, "ssid"), GetString(args, "pass")));
        } else if (name == "status") {
          std::lock_guard<std::mutex> l(g_state.m);
          result->Success(EncodableValue(EncodableMap{{EncodableValue("state"), EncodableValue(g_state.state)},
                                                      {EncodableValue("error"), EncodableValue(g_state.error)}}));
        } else if (name == "startHotspot") {
          const auto* args = std::get_if<EncodableMap>(call.arguments());
          result->Success(StartHotspot(GetString(args, "ssid"), GetString(args, "pass")));
        } else if (name == "hotspotStatus") {
          std::lock_guard<std::mutex> l(g_hs.m);
          result->Success(EncodableValue(EncodableMap{{EncodableValue("state"), EncodableValue(g_hs.state)},
                                                      {EncodableValue("error"), EncodableValue(g_hs.error)},
                                                      {EncodableValue("ssid"), EncodableValue(g_hs.ssid)},
                                                      {EncodableValue("pass"), EncodableValue(g_hs.pass)}}));
        } else if (name == "stopHotspot") {
          StopHotspot();
          result->Success();
        } else if (name == "stopGroup") {
          StopPublisher();
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

void ShutdownWifiDirectChannel() {
  StopPublisher();
  StopHotspot();
  g_channel.reset();
}
