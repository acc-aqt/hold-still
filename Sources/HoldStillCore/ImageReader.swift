import Foundation

struct ReadImage {
    let data: Data
    let wasDownloaded: Bool
}

/// Reads image data from Photos, downloading it from iCloud when it isn't on this Mac.
struct ImageReader {
    let library: any PhotoLibrary
    let interface: CommandLineInterface

    /// Photos may not keep what it downloads, so `downloadedEarlier` avoids downloading the same data again.
    func read(_ photoID: Photo.ID, downloadedEarlier: Data? = nil) async throws(ConversionFailure) -> ReadImage {
        do {
            return ReadImage(data: try await library.imageData(ofPhoto: photoID), wasDownloaded: false)
        } catch PhotoLibraryError.onlyInICloud {
            if let downloadedEarlier {
                return ReadImage(data: downloadedEarlier, wasDownloaded: true)
            }
            return ReadImage(data: try await download(photoID), wasDownloaded: true)
        } catch {
            throw .originalUnreadable(error.localizedDescription)
        }
    }

    private func download(_ photoID: Photo.ID) async throws(ConversionFailure) -> Data {
        let progress = DownloadProgress(interface: interface)
        defer { progress.end() }
        do {
            for try await event in library.downloadImageData(ofPhoto: photoID) {
                switch event {
                case .finished(let data):
                    return data
                case .progress(let fraction):
                    progress.show(fraction)
                }
            }
        } catch PhotoLibraryError.networkError {
            throw .offline
        } catch {
            throw .downloadFailed(error.localizedDescription)
        }
        throw .downloadFailed("Photos ended the download early.")
    }
}

final class DownloadProgress {
    private let interface: CommandLineInterface
    private var shownPercent = 0

    init(interface: CommandLineInterface) {
        self.interface = interface
        interface.showDownloading(percent: shownPercent)
    }

    func show(_ fraction: Double) {
        guard fraction.isFinite else { return }
        let percent = Int(min(max(fraction, 0), 1) * 100)
        if percent != shownPercent {
            shownPercent = percent
            interface.showDownloading(percent: percent)
        }
    }

    func end() {
        interface.showDownloadEnded()
    }
}
