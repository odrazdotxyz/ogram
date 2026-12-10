# Building the core for the phone

The app calls the core through [gomobile bind](https://pkg.go.dev/golang.org/x/mobile/cmd/gomobile): an Android
library (`.aar`) and, on a Mac, an iOS framework (`.xcframework`). Only the package `mobile` is bound; gomobile is a
tool dependency of this module, so its version is the one in `go.mod`.

## Android (Linux, macOS or Windows)

For the app, `tool/build_core_android.sh` (at the repository root) does this, into `android/app/libs/`.

Needs a JDK (17), the Android SDK and NDK.

```sh
cd core
go install golang.org/x/mobile/cmd/gomobile golang.org/x/mobile/cmd/gobind
export ANDROID_HOME=$HOME/Android/Sdk ANDROID_NDK_HOME=$HOME/Android/Sdk/ndk/<version>
mkdir -p build
gomobile bind -target=android -androidapi 30 -javapkg xyz.odraz.ogram.core -o build/ogramcore.aar ./mobile
```

The `.aar` holds `classes.jar` (package `xyz.odraz.ogram.core.mobile`: `Mobile.new_(...)` opens the core, as `new` is
a Java keyword; errors are `CoreError`, whose message is the JSON `{"code","message"}`) and
`jni/{arm64-v8a,armeabi-v7a,x86,x86_64}/libgojni.so`. CI builds it on every pull request (job `bind-android`, the
artifact `ogramcore-aar`).

## iOS (a Mac with Xcode)

```sh
cd core
go install golang.org/x/mobile/cmd/gomobile golang.org/x/mobile/cmd/gobind
mkdir -p build
gomobile bind -target=ios,iossimulator -iosversion 15 -prefix OGR -o build/OgramCore.xcframework ./mobile
```

Not run yet: iOS builds wait for the Mac.

## Using it from the app

- Every call blocks: call it from a background thread (a Kotlin coroutine on `Dispatchers.IO`, a Swift `Task`).
- The callbacks the app implements (`SecretStore`, `AssetSource`, `Progress`) may be called on any thread, several
  at once.
- One data folder is opened once per process; the background worker's `new_` shares the app's core. Close every
  core you open.
- `Sync` does not check the "enabled", "wifiOnly" and "chargingOnly" settings: the scheduler (WorkManager, BGTask)
  does, and starts automatic runs only when they allow it. "Sync now" runs regardless.

## Minimum systems

Android 11 (API 30), for the system's trash, and iOS 15.

## Decisions behind the bridge

- **gomobile bind**, called from Kotlin and Swift in the app's own small Flutter plugin, rather than a gRPC server on
  the loopback address (the pilot's way): no port other apps on the phone can reach, no protobuf toolchain, and
  Android's WorkManager can run a sync from Kotlin without starting Dart.
- **Resume** of an interrupted upload is per file: a sync run goes on with the next file, and a file that was cut off
  starts again (nothing half-written stays on the server). Resuming inside a large video needs chunked uploads,
  which the SDK does not have yet.
- **The core keeps the sync and trash settings** (`settings.json` in its data folder), so a background run uses the
  same settings as the app. Appearance stays in the app.
- **One server and one S3 storage.** Removing the server forgets its secrets and empties the index.
- Sync backs up **newest first**, and confirms a name-and-size match by hash before treating a picture as already
  on the server.
