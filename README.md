<p align="center">
  <img src="icon/icon.png" width="128" alt="Hold Still icon">
</p>

# Hold Still

Hold Still frees space by replacing the Live Photos in albums you choose with still photos. It's a command-line tool for macOS.

Photos can't remove a Live Photo's video, so Hold Still makes a new photo from its image, checks it, then deletes the original.

> [!WARNING]
> Hold Still deletes photos and hasn't been fully tested. I recommend, to initially test it on a set of photos you can afford to lose.

## Before you start

- **Deletions reach all your devices** if you use iCloud Photos.
- **Check your iCloud storage.** If you're over your limit, deleted originals are gone at once and can't be recovered. Hold Still asks about this on every run. If you don't answer yes, it exports the originals to a folder first.
- **Avoid iCloud Shared Photo Library.** Hold Still may not detect shared photos. The new stills go into your personal library, and deleting shared photos can affect other people.

### What is lost

- The video and its sound
- The date the photo was added to Photos
- Names on faces, which Photos has to recognize again
- Possibly the photo's title, and its place in some albums

The date, location, filename, caption, keywords, rating, favorite and hidden status, and albums are kept. If any of them doesn't match, the original isn't deleted.

### What is skipped

- Edited photos
- Loop, Bounce and Long Exposure photos, which need the video
- Photos that Photos doesn't allow deleting
- Formats other than JPEG and HEIC, and images that can't be checked safely
- Originals you've recovered after converting them

## Requirements

- macOS 27 or later
- Apple's command line tools (`xcode-select --install`); you don't need Xcode

## Build

```
git clone https://github.com/acc-aqt/hold-still.git
cd hold-still
./build.sh
```

## Use

```
./hold-still
```

1. **Allow access.** Choose Allow Full Access when macOS asks. It asks again after each build. If you can't type afterwards, click the terminal.
2. **Choose albums** by number, such as `1, 3`. A photo in any of them is converted, even if it's also in other albums. Smart albums and shared albums aren't listed.
3. **Check the preview.** Nothing changes until you answer the questions after it.
4. **Confirm the deletion** when macOS asks. There's a prompt for each batch of up to 50 photos.

### Get your space back

Disk use goes up at first: originals stay in Recently Deleted for up to 30 days. Check your new stills, then empty Recently Deleted in Photos. **After that, you can't recover the originals.**

Hold Still stops before free space drops below about 5 GB. To continue, empty Recently Deleted and run it again.

If this Mac uses Optimize Mac Storage, you may save less space here than in iCloud.

### If a run is interrupted

Run Hold Still again on the same Mac and choose the same albums. It reuses the stills it already made, and checks them again before deleting anything.

If it asks whether to make new stills, look in Photos first. If they're there, answer no, or you'll end up with two.

It keeps its progress in `~/Library/Application Support/Hold Still/Journal`. Don't delete that folder while photos are waiting to be converted.

## Development

`./test.sh` runs the tests. They use a fake photo library and never touch Photos.

## License

[MIT](LICENSE)
