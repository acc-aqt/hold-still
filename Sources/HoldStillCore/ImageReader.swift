import Foundation

struct ReadImage {
    let data: Data
    let wasDownloaded: Bool
}

/// Reads image data from Photos, downloading it from iCloud when it isn't on this Mac.
struct ImageReader {
    let library: any PhotoLibrary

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
        do {
            for try await event in library.downloadImageData(ofPhoto: photoID) {
                if case .finished(let data) = event {
                    return data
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
