// Every profile's downloads, for the bridge: each change of each download, and pause, resume, cancel, keep and discard by id
// (CraEngine.h's browser:didUpdateDownload: and +controlDownload:action:).
#ifndef CRA_DOWNLOADS_H_
#define CRA_DOWNLOADS_H_

#include <cstdint>

namespace download {
class DownloadItem;
}

namespace cra {

// `removed`: Chrome is dropping the download from its list (an extension's chrome.downloads.erase, chrome://downloads'
// Remove); the item is deleted right after (GitHub #1382).
using DownloadUpdated = void (*)(download::DownloadItem* item, bool removed);

// Once Chrome is up: watches the downloads of every profile loaded now and later, off the record too.
void StartDownloads(DownloadUpdated updated);

// The download's id in Cra, the one its app gets and gives back: unique across profiles and never used again while Cra
// runs. Chromium counts downloads per profile, so two profiles each have a download 1 (GitHub #3052); its own number
// (GetId) stays what chrome.downloads shows extensions. UI thread only, as the item is.
uint32_t DownloadId(download::DownloadItem* item);

enum class DownloadControl { kPause, kResume, kCancel, kKeep, kDiscard };
// False when no download in progress has that DownloadId, or it isn't held for keep and discard (download_hold.h).
bool ControlDownload(uint32_t id, DownloadControl control);

}  // namespace cra

#endif  // CRA_DOWNLOADS_H_
