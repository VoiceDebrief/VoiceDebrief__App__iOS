# Large video intake, on-device processing and S3 multipart upload in a native iOS app: research map

Date: 8 December 2026. Scope: Swift, SwiftUI, Apple SDK only. Authority: developer.apple.com documentation (read through its DocC JSON), WWDC session transcripts on developer.apple.com, and Apple DTS replies on the Apple Developer Forums. Every claim names its source. **Unverified** means I could not confirm it on developer.apple.com.

> **Version note.** It is December 2026, so iOS 27 is the current release. Apple's documentation now lists several relevant APIs as **iOS 27.0**: resumable export, `AVAssetWritingPlanner`, `AssetInputSequenceProvider`, Foundation Models `Attachment` (images) and `AES.GCM.seal(inPlace:)`. The `[iOS 27]` tag marks these. An app that targets iOS 26 needs `if #available(iOS 27, *)` for them.

---

## 0. Summary

1. **Getting the file in.** Load the original with `PhotosPicker` (encoding `.current`) and a `Transferable` `FileRepresentation`, then move the received file into the app's own container straight away. Alternatively, use `PHAssetResourceManager.writeData(for:toFile:options:)`, which streams the original to a file, downloads it from iCloud when `isNetworkAccessAllowed` is set, and reports progress. That route needs Photos library authorisation. Neither route needs the file in memory.
2. **Survival.** Two mechanisms carry an upload past the Lock Screen:
   - A **background `URLSession`**, which is out of process, uploads from files only, and survives suspension and termination by the system. It is high latency and system-scheduled.
   - **`BGContinuedProcessingTask`** (iOS 26). A user-started task that keeps the app running in the background with a system Live Activity showing progress. It may use the network, CPU and (with an entitlement) the GPU.
   
   Apple DTS describes combining them as reasonable: process under the continued task, then hand finished files to a background session.
3. **The 3600 s part-URL expiry is the biggest design risk on iOS.** Background sessions start transfers when the system judges conditions favourable. Tasks created while the app is in the background are always discretionary. Failed tasks are retried "at increasing time intervals", or restarted from the beginning. Any of these can push a part's PUT past its one-hour signature. Plan for a server endpoint that re-signs individual parts.
4. **Encryption.** CryptoKit's `AES.GCM.seal` takes the whole plaintext. There is no streaming AES-GCM API in the public SDK. Whole-file GCM over 3 GB therefore means holding or memory-mapping 3 GB. Per-part sealing (one GCM message per part) fits the platform and the background-session rule that uploads must come from files. `seal(inPlace:)` [iOS 27] reduces copies but is still one buffer.
5. **On device.**
   - `AVAssetExportSession`: async `export(to:as:)`, plus `states(updateInterval:)` [iOS 18] for progress.
   - Presets include `AVAssetExportPreset1280x720` (H.264), `AVAssetExportPresetHEVC1920x1080` and `AVAssetExportPresetAppleM4A` (audio only). There is **no HEVC 720p preset**; a custom bitrate needs `AVAssetWriter`.
   - `AVMutableVideoComposition` is **deprecated in iOS 26**. The replacement is `AVVideoComposition.Configuration`.
   - `SpeechAnalyzer` transcribes from an `AVAudioFile`. Its model runs outside the app's memory.
   - Foundation Models' on-device context is 4096 tokens per session (TN3193) and it is rate-limited in the background.
   - Apple has no API that understands video directly. Sampled frames can go to Vision, or as image attachments to Foundation Models [iOS 27].
6. **A new Apple route.** iOS 26.1 added a **Photos Background Resource Upload extension**: the system uploads Photos asset resources on your behalf. It needs full library access, it sends the resource as Photos holds it (so **not end-to-end encrypted**), and it is designed for backup. It does not fit this app as is; it is noted for completeness.

---

## A. Getting the file in without transcoding or memory blowup

### A1. PhotosPicker (SwiftUI) with Transferable and FileRepresentation
- **Availability.** `PhotosPicker`, `PhotosPickerItem` and `FileRepresentation` from iOS 16.
  - Encoding policy `PhotosPickerItem.EncodingDisambiguationPolicy.current`: "chooses the current encoding to avoid transcoding, if possible" ([doc](https://developer.apple.com/documentation/photosui/photospickeritem/encodingdisambiguationpolicy/current)).
- **Permissions.** None for the picker itself. It runs out of process and is "private by default" ([Delivering an Enhanced Privacy Experience](https://developer.apple.com/documentation/photokit/delivering-an-enhanced-privacy-experience-in-your-photos-app); that page describes PHPicker, which PhotosPicker wraps).
- **How large files arrive.** `FileRepresentation` is the representation "for transferring types that involve a large amount of data… a lengthy video" ([doc](https://developer.apple.com/documentation/coretransferable/filerepresentation)).
  - The importing closure receives a `ReceivedTransferredFile`. The file "is only guaranteed to exist within the `importing` closure… make a copy" ([init doc](https://developer.apple.com/documentation/coretransferable/filerepresentation/init(contenttype:shouldattempttoopeninplace:exporting:importing:))).
  - Do a file move or copy inside the closure, never `Data`.
  - Use a precise content type (`.movie`, `.quickTimeMovie` or `.mpeg4Movie`). The doc recommends the closest type.
- **Progress and iCloud.** `loadTransferable(type:completionHandler:)` returns a `Progress`. It can fail "if the picker tries to download data from iCloud Photos without a network connection" ([PhotosPickerItem](https://developer.apple.com/documentation/photosui/photospickeritem)). The sample notes "some large files may take a long time to download" ([Bringing Photos picker to your SwiftUI app](https://developer.apple.com/documentation/photokit/bringing-photos-picker-to-your-swiftui-app)).
- **Asset identifier.** `PhotosPickerItem.itemIdentifier` is the local identifier. It is `nil` unless the picker is created with a photo library (`photoLibrary: .shared()`) ([doc](https://developer.apple.com/documentation/photosui/photospickeritem/itemidentifier)). Fetching the `PHAsset` from it is a PhotoKit call and needs library authorisation (see A2).
- **Gotchas.**
  - `.current` avoids transcoding only "if possible". Without it the system "may perform additional transcoding" ([preferredAssetRepresentationMode](https://developer.apple.com/documentation/photosui/phpickerconfiguration-swift.struct/preferredassetrepresentationmode)).
  - The copy of a 3 GB file takes real time. Wrap it in `beginBackgroundTask` (about 30 s, see C3), or in a `BGContinuedProcessingTask` started from the user's tap (C2), so that locking the phone does not kill it.
  - The file Photos hands over may be an edited rendition rather than the original. That depends on the asset; it is unverified which you get for edited videos.

### A2. PHAsset and PHAssetResourceManager (PhotoKit)
- **API.** `PHAssetResourceManager.writeData(for:toFile:options:completionHandler:)`, plus an async variant. Available from iOS 9.
  - "Photos progressively writes the data into the specified file", downloading from the network depending on options ([doc](https://developer.apple.com/documentation/photos/phassetresourcemanager/writedata(for:tofile:options:completionhandler:))).
  - It streams to disk with no in-memory blob.
  - The completion handler runs on an arbitrary serial queue.
- **Options.** `PHAssetResourceRequestOptions.isNetworkAccessAllowed`: if `true`, Photos downloads from iCloud; if `false` (the default), you get an error saying network access is required ([doc](https://developer.apple.com/documentation/photos/phassetresourcerequestoptions/isnetworkaccessallowed)). `progressHandler` reports download progress ([doc](https://developer.apple.com/documentation/photos/phassetresourcerequestoptions/progresshandler)).
- **Resource types.**
  - `PHAssetResourceType` includes `.video`, `.fullSizeVideo` (an edited rendition), `.adjustmentBaseVideo`, `.pairedVideo` and others ([doc](https://developer.apple.com/documentation/photos/phassetresourcetype)).
  - Pick `.video` for the original as captured, or `.fullSizeVideo` if the user edited it. Selection logic is yours.
- **Permissions.**
  - Info.plist key `NSPhotoLibraryUsageDescription`. Without it the app crashes on access.
  - `PHPhotoLibrary.requestAuthorization(for: .readWrite)`. Limited access exists (iOS 14+) ([privacy article](https://developer.apple.com/documentation/photokit/delivering-an-enhanced-privacy-experience-in-your-photos-app)).
  - With limited access only the user-selected assets are visible. Whether an asset chosen in PhotosPicker becomes fetchable under limited access is **unverified**.
- **Why prefer it.** Explicit original-resource choice, native iCloud download with progress, and streaming to a file you name (for example in the app group container).
- **Gotcha.** It adds a permission prompt, which is a privacy cost, and App Review expects a clear purpose string.

### A3. PHPickerViewController (UIKit)
- `PHPickerConfiguration.preferredAssetRepresentationMode = .current`: "The system uses the current representation and avoids transcoding, if possible" ([doc](https://developer.apple.com/documentation/photosui/phpickerconfiguration-swift.struct/preferredassetrepresentationmode)). Available from iOS 14.
- Results arrive as `NSItemProvider`. Use `loadFileRepresentation(forTypeIdentifier:completionHandler:)`, which "writes a copy… to a temporary file, which the system deletes when the completion handler returns" ([doc](https://developer.apple.com/documentation/foundation/nsitemprovider/loadfilerepresentation(fortypeidentifier:completionhandler:))). Move it synchronously inside the handler.
- Use this route only if you need UIKit control. PhotosPicker covers the same ground in SwiftUI.

### A4. Files (fileImporter, security-scoped URLs)
- SwiftUI `fileImporter(isPresented:allowedContentTypes:allowsMultipleSelection:onCompletion:)`, iOS 14+.
  - It "provides security-scoped URLs. Call `startAccessingSecurityScopedResource`… and `stopAccessingSecurityScopedResource`" ([doc](https://developer.apple.com/documentation/swiftui/view/fileimporter(ispresented:allowedcontenttypes:allowsmultipleselection:oncompletion:))).
  - Unbalanced calls leak kernel resources, and the app eventually cannot add sandbox locations until relaunch ([doc](https://developer.apple.com/documentation/foundation/url/startaccessingsecurityscopedresource())).
- **Gotchas.**
  - A file in iCloud Drive or a third-party provider may not be local yet. Coordinated reading (`NSFileCoordinator`) triggers the download; the details for each provider are **unverified**.
  - Copy into your container before handing anything to a background `URLSession`. nsurlsessiond reads the file after your process may have dropped its security scope. That this breaks is **unverified**, but copying is the safe default.

### A5. Share extension
- **Memory.** Apple's App Extension Programming Guide (archived) says "Memory limits for running app extensions are significantly lower than the memory limits imposed on a foreground app", and the system "may aggressively terminate extensions" ([guide](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/ExtensionCreation.html)). The often-quoted **~120 MB figure is unverified**: Apple does not publish a number.
- **Handing off large files.**
  - Same guide, "Performing Uploads and Downloads": start a **background** `URLSession` upload from the extension. The extension can then finish and be terminated "without affecting the outcome of the task". The containing app is launched in the background via `application(_:handleEventsForBackgroundURLSession:completionHandler:)` when the task completes ([guide](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/ExtensionScenarios.html)).
  - You must set `URLSessionConfiguration.sharedContainerIdentifier` to an app group. Otherwise "the URL session is invalidated upon creation" ([doc](https://developer.apple.com/documentation/foundation/urlsessionconfiguration/sharedcontaineridentifier)).
- **Practical pattern.** In the extension, use `loadFileRepresentation` to get a temporary file and move it into the app group container (a file move, no memory). Record a job in shared storage and finish. The main app picks the job up on next launch, or the extension starts the background upload itself.
- **Gotcha.** Per-part encryption of 3 GB inside an extension is risky: memory, the watchdog and time. Hand the plaintext file to the app and encrypt there. Doing it in the extension is **not recommended** (Apple gives no explicit limit).
- **Entitlements.** App Groups (`com.apple.security.application-groups`) on both targets.

### A6. Drag and drop on iPad
- SwiftUI `dropDestination(for:)` works with `Transferable` types, so a `FileRepresentation` movie type works as in A1. UIKit drops deliver `NSItemProvider`, and `loadFileRepresentation` has the same temporary-file rule (A3).
- Drag from Photos into your app on iPad works with these APIs. **Unverified**: whether a drag from Photos delivers the original or a transcoded rendition.

### A7. Disk space
- Use `URLResourceValues.volumeAvailableCapacityForImportantUsage`, iOS 11+ ([doc](https://developer.apple.com/documentation/foundation/urlresourcevalues/volumeavailablecapacityforimportantusage)).
  - Apple says to query "important" usage for data stored at the user's request, and "opportunistic" usage for predictive downloads ([Checking Volume Storage Capacity](https://developer.apple.com/documentation/foundation/checking-volume-storage-capacity)).
  - The important figure can include space the system could free by purging, so it is larger than the raw free space.
- **Budget for 3 GB:**
  - the original copy (3 GB);
  - an optional export (for example 720p, a few hundred MB);
  - encrypted part files: 3 GB if all are pre-written, or N × 10 MiB with a sliding window;
  - an iCloud download staging copy, if any.
- Check before copying, and again before pre-writing part files.

---

## B. Uploading while the app is not in the foreground

### B1. Background URLSession: what it is
- `URLSessionConfiguration.background(withIdentifier:)` (iOS 8+) hands transfers "to the system, which handles the transfers in a separate process… transfers continue even when the app itself is suspended or terminated" ([doc](https://developer.apple.com/documentation/foundation/urlsessionconfiguration/background(withidentifier:))).
- **Force quit kills it.** "If the user terminates the app from the multitasking screen, the system cancels all of the session's background transfers… does not automatically relaunch apps that were force quit" (same doc).
- **Limits** ([Downloading files in the background](https://developer.apple.com/documentation/foundation/downloading-files-in-the-background), "Comply with background transfer limitations"):
  - A delegate is required; no completion handlers.
  - HTTP and HTTPS only.
  - Redirects are always followed.
  - **"Only upload tasks from a file are supported (uploads from data instances or a stream fail after the app exits)."**
- **Upload API.** `uploadTask(with:fromFile:)`. "The body stream and body data in this request object are ignored" ([doc](https://developer.apple.com/documentation/foundation/urlsession/uploadtask(with:fromfile:))). Each part therefore has to exist as **its own file** (the encrypted part bytes), with the presigned URL and `PUT` in the `URLRequest`.
- **No background mode needed.** The Background Modes table has no entry for background `URLSession` ([Configuring background execution modes](https://developer.apple.com/documentation/xcode/configuring-background-execution-modes)).

### B2. Scheduling: discretionary, rate limiting, latency
- **`isDiscretionary`** ([doc](https://developer.apple.com/documentation/foundation/urlsessionconfiguration/isdiscretionary)):
  - The default is `false`.
  - It applies "only to transfers that your app starts while it is in the foreground. For transfers started while your app is in the background, the system always starts transfers at its discretion… assumes this property is true".
  - Discretionary transfers may be delayed "until the device is plugged in and connected to the network via Wi-Fi".
- **The resume rate limiter** ([Downloading files in the background](https://developer.apple.com/documentation/foundation/downloading-files-in-the-background), "Use background sessions efficiently"). The article is written about downloads; that it applies equally to uploads is a reasonable reading but is **not stated**.
  - "When the system resumes or relaunches your app, it uses a rate limiter… When your app starts a new download task while in the background, the task doesn't begin until the delay expires. The delay increases each time the system resumes or relaunches your app."
  - The delay "is reset to 0 whenever the user brings your app to the foreground".
  - Apple's advice: use one session and "start many… tasks at once". But "each task has its own overhead… If you find you need to launch thousands of… tasks, change your design to perform fewer, larger transfers."
- **DTS on latency** (Quinn, [forum 806116](https://developer.apple.com/forums/thread/806116)): background sessions "have high latency… will only start a transfer when conditions are favourable… In many cases the background session will delay the transfer until the evening, when the device has access to both Wi-Fi and mains power." He recommends a standard session for small latency-critical transfers and a background session for large ones.
- **DTS on choosing** (Kevin Elliott, [forum 777033](https://developer.apple.com/forums/thread/777033)): use the background session "for large and/or lower priority transfers and the standard session for transfers you want done now". Also: `timeoutIntervalForResource` "should generally be in days+, never minutes". The default is 7 days ([doc](https://developer.apple.com/documentation/foundation/urlsessionconfiguration/timeoutintervalforresource)).
- **Retries** ([WWDC23 10006 "Build robust and resumable file transfers"](https://developer.apple.com/videos/play/wwdc2023/10006/)): "If a task is interrupted, the system will try to resume the task at increasing time intervals. If the task cannot be resumed, the system will automatically retry the task from the beginning… Background session always waits for connectivity."
- **What this means for 3600 s presigned parts:**
  - If you create all 300 part tasks in the foreground with `isDiscretionary = false`, most will run promptly while conditions are good.
  - Some will be retried later. A retry or start more than an hour after initiation gets **403 from S3** (signature expired), and the system will not re-sign it for you.
  - Tasks created after a background wake are discretionary and rate-limited, so they are very likely to miss the hour.
  - **Recommendation for the server:** an endpoint to re-sign one part, or several, at any time. S3 allows re-presigning `UploadPart` for an existing upload ID; that is S3 behaviour, not Apple, and outside this research.
- **Hints:**
  - `countOfBytesClientExpectsToSend`: the system uses it "to optimize the scheduling"; set it to the part size plus headers ([doc](https://developer.apple.com/documentation/foundation/urlsessiontask/countofbytesclientexpectstosend)).
  - `earliestBeginDate` works only on background sessions and only delays ([doc](https://developer.apple.com/documentation/foundation/urlsessiontask/earliestbegindate)).
- **Diagnostics.** Apple's Background Networking profile shows how the system schedules tasks (mentioned in the downloading article).

### B3. Parallelism and connections
- `httpMaximumConnectionsPerHost`: the default is 6, it is per session, it applies to HTTP/1.1 only, and "HTTP/2 and later… ignore this property" ([doc](https://developer.apple.com/documentation/foundation/urlsessionconfiguration/httpmaximumconnectionsperhost)). Which HTTP version S3 negotiates with URLSession is not Apple's to document, so that is **unverified**.
- Creating all 300 part tasks at once in one background session matches Apple's "many tasks at once" advice, though 300 sits between "a few" and "thousands". With 10 MiB parts a 3 GB file is about 300 tasks; S3 allows up to 5 GiB per part, so 64 to 100 MiB parts would cut the count to 30 to 50. **The server fixes the part size at 5 to 10 MiB today; larger parts would reduce task overhead on iOS.** This is a recommendation, not an Apple rule.
- How many tasks nsurlsessiond actually runs at once is not documented (**unverified**).

### B4. Network policy flags
- `waitsForConnectivity` is "ignored by background sessions, which always wait for connectivity" ([doc](https://developer.apple.com/documentation/foundation/urlsessionconfiguration/waitsforconnectivity)).
- `allowsCellularAccess`, `allowsExpensiveNetworkAccess` and `allowsConstrainedNetworkAccess` (Low Data Mode), iOS 13+. A task fails with `networkUnavailableReason` `.expensive` or `.constrained` when no suitable interface exists ([expensive](https://developer.apple.com/documentation/foundation/urlsessionconfiguration/allowsexpensivenetworkaccess), [constrained](https://developer.apple.com/documentation/foundation/urlsessionconfiguration/allowsconstrainednetworkaccess)).
  - Apple's tip is to base policy on constrained (Low Data Mode) rather than expensive.
  - For a 3 GB user-started upload, offer a setting such as "Use mobile data". Respect Low Data Mode by default.
- `multipathServiceType` needs the Multipath entitlement ([doc](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.networking.multipath)). "Multipath TCP requires the destination server to have Multipath TCP enabled" ([Improving network reliability using Multipath TCP](https://developer.apple.com/documentation/foundation/improving-network-reliability-using-multipath-tcp)). Whether S3 endpoints support MPTCP is not Apple's to say, but they are not known to, so this brings **no expected benefit**. Skip it.

### B5. Resumable uploads (iOS 17)
- URLSession supports "resumable uploads according to the latest resumable upload protocol draft… the server… must also support this protocol" ([Pausing and resuming uploads](https://developer.apple.com/documentation/foundation/pausing-and-resuming-uploads)).
  - `uploadTask(withResumeData:)`, iOS 17+ ([doc](https://developer.apple.com/documentation/foundation/urlsession/uploadtask(withresumedata:))).
  - Background sessions "handle resumption automatically".
- The protocol uses `Upload-Incomplete`, a resume URL, `HEAD` for the offset and `PATCH` for the rest ([WWDC23 10006](https://developer.apple.com/videos/play/wwdc2023/10006/)). **S3 presigned PUT does not speak this draft** (S3 behaviour, outside Apple docs), so it does not help. Without server support the request "simply continues as a regular upload".
- Your resumability unit is the **part**: re-PUT a failed 10 MiB part. Multipart upload already gives you resumption at part granularity.

### B6. Persisting task-to-part mapping and ETags after relaunch
- **`taskDescription`.** "The system doesn't interpret this value… a key to track the task in your own data structures" ([doc](https://developer.apple.com/documentation/foundation/urlsessiontask/taskdescription)). Store, for example, `"<uploadId>:<partNumber>"`.
  - That it persists across app relaunch for background tasks is widely relied on, but **not stated on that page** (unverified as documentation).
  - Persist your own table as well: uploadId, part number, part file path, task identifier, state and ETag.
- **Relaunch.**
  - "If the system terminated the app while it was suspended, the system relaunches the app in the background… recreate the background session… using the same session identifier" ([Downloading files in the background](https://developer.apple.com/documentation/foundation/downloading-files-in-the-background)).
  - `application(_:handleEventsForBackgroundURLSession:completionHandler:)` is called "after all background transfers associated with an URLSession object are done". Store the handler and call it from `urlSessionDidFinishEvents(forBackgroundURLSession:)` on the main queue ([delegate doc](https://developer.apple.com/documentation/uikit/uiapplicationdelegate/application(_:handleeventsforbackgroundurlsession:completionhandler:))). There is an async variant.
  - "At launch time, the app does not call this method if there are uploads… in progress but not yet finished… recreate the session object yourself."
  - SwiftUI equivalent: `.backgroundTask(.urlSession(...))`, iOS 16+ ([doc](https://developer.apple.com/documentation/swiftui/backgroundtask/urlsession)).
  - Reconcile with `session.getAllTasks` (standard URLSession API) to list live tasks and match them by `taskDescription`.
- **ETag.**
  - `URLSessionTask.response` is "the server's response", of type `URLResponse?` ([doc](https://developer.apple.com/documentation/foundation/urlsessiontask/response)). For HTTP it is an `HTTPURLResponse`; read `value(forHTTPHeaderField: "ETag")` in `urlSession(_:task:didCompleteWithError:)`.
  - That headers are available for background upload tasks after relaunch is **not stated explicitly** in Apple docs. It is standard practice, but test it.
  - **Fallback:** call S3 `ListParts` on the server side to recover ETags. That is S3 behaviour, so this is a strategy note.
  - A native client has no CORS and no `ExposeHeaders` issue.
- **Retry gotcha.** A part PUT is idempotent in S3 terms: the last write wins and gives a new ETag. Always keep the ETag from the **latest** successful completion.

---

## C. Keeping work going

### C1. BGTaskScheduler and BGProcessingTask
- `BGProcessingTaskRequest`, iOS 13+: "launch your app in the background to execute a processing task that can take minutes" ([doc](https://developer.apple.com/documentation/backgroundtasks/bgprocessingtaskrequest)).
  - It needs the `processing` background mode ([background modes](https://developer.apple.com/documentation/xcode/configuring-background-execution-modes)) and the identifier in `BGTaskSchedulerPermittedIdentifiers` ([doc](https://developer.apple.com/documentation/bundleresources/information-property-list/bgtaskschedulerpermittedidentifiers)).
  - Register at launch ([WWDC25 227](https://developer.apple.com/videos/play/wwdc2025/227/)).
- **Timing is not yours.** DTS: "you have very little control over when a background task actually runs" ([forum 777033](https://developer.apple.com/forums/thread/777033)). It is useful for overnight catch-up, such as re-encrypting or re-queuing parts while on charger, **not** for a user waiting on an upload.

### C2. BGContinuedProcessingTask (iOS 26)
- **API** (all iOS 26.0, iPadOS 26.0, Mac Catalyst 26.0):
  - `BGContinuedProcessingTaskRequest(identifier:title:subtitle:)`.
  - `.strategy`: `BGContinuedProcessingTaskRequest.SubmissionStrategy`, either `.queue` (the default) or `.fail`.
  - `.requiredResources`: `BGContinuedProcessingTaskRequest.Resources`, for example `.gpu`.
  - `BGTaskScheduler.supportedResources`.
  - `BGContinuedProcessingTask`, which conforms to `ProgressReporting` and has `title`, `subtitle` and `updateTitle(_:subtitle:)`.
  - `expirationHandler` and `setTaskCompleted(success:)`.
  - Sources: [BGContinuedProcessingTask](https://developer.apple.com/documentation/backgroundtasks/bgcontinuedprocessingtask), [Request](https://developer.apple.com/documentation/backgroundtasks/bgcontinuedprocessingtaskrequest), [supportedResources](https://developer.apple.com/documentation/backgroundtasks/bgtaskscheduler/supportedresources).
- **What it allows** ([Performing long-running tasks on iOS and iPadOS](https://developer.apple.com/documentation/backgroundtasks/performing-long-running-tasks-on-ios-and-ipados)):
  - It starts in the foreground "only in response to someone's action, such as tapping a button".
  - In the background it "can also use the network and perform intensive CPU-based operations". GPU use is possible on supported devices.
  - Apple's example list starts with "Exporting video in a film-editing app".
  - **So yes, AVAssetExportSession export and in-process upload can run under it** (Apple names video export explicitly; network use is stated).
- **Requirements:**
  - The identifier goes in `BGTaskSchedulerPermittedIdentifiers`, prefixed with the bundle ID.
  - **Wildcard:** "continued processing tasks support a new wildcard notation with a dynamic suffix… begin with your bundle ID, followed by some semantic context… the dot asterisk, indicating a dynamic suffix will be appended… at registration and submission" ([WWDC25 227 transcript](https://developer.apple.com/videos/play/wwdc2025/227/)). For example, plist `com.example.app.upload.*` and runtime `com.example.app.upload.<uploadId>`. The exact plist string format is from the transcript; the session code did not show it.
  - GPU needs the **Background GPU Access** entitlement (`com.apple.developer.background-tasks.continued-processing.gpu`), and you should check `supportedResources.contains(.gpu)` ([entitlement doc](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.background-tasks.continued-processing.gpu)).
  - Whether a `UIBackgroundModes` entry is required for continued processing tasks: **unverified**. The docs do not say.
- **Registration.** Unlike other BG tasks, "launch handlers don't need to be registered before your app finishes launching… dynamically register these handlers when the intent to use them is expressed" (WWDC25 227). Register, then `submit(_:)`.
- **Progress and UI:**
  - The system shows title, subtitle and progress in a **Live Activity**, and the user can cancel there.
  - "Tasks that do not report any progress will be expired". The system "prioritizes the termination of tasks that reflect minimal or no progress" under constraint. If progress is slow, "the system will prompt the initiator, asking if they want the work to continue" (WWDC25 227 and the article).
  - Report through `task.progress` (`totalUnitCount` and `completedUnitCount`), for example bytes encrypted plus bytes acknowledged.
- **Cancellation.**
  - User cancellation calls the expiration handler.
  - "The system cancels any running tasks if a person closes the app in the app switcher, but the app doesn't receive an indication of cancellation in that case" (article).
  - With `.fail`, the request "fails right away if it can't begin… when the system reaches a maximum number of concurrent tasks". The maximum is undocumented.
- **Not for automatic work.** "Avoid automatic workloads like maintenance, backups, or photo syncing… may lead to your app's task being canceled" (WWDC25 227). An upload the user starts is the intended use: "publishing social media content" is one of Apple's examples.
- **Combining it with a background URLSession** ([forum 796915](https://developer.apple.com/forums/thread/796915)):
  - A developer doing multi-GB S3 uploads with the AWS SDK, which uses a background session, saw the continued task fail after about 30 s. Their own hypothesis was a lack of progress updates.
  - DTS (Quinn): "I'm not aware of any fundamental incompatibility". He described exporting under a continued task and uploading finished files in a background session, "so that if the user (or OS) cancels your continued processing task… the files that you've exported so far will continue to upload."
  - **Design implication:** drive `task.progress` from **your own** delegate callbacks, for example `urlSession(_:task:didSendBodyData:...)` for parts in flight and per-part completions. Do not let progress stall. Whether background-session delegate callbacks keep arriving while the app is backgrounded but kept alive by the continued task is **unverified**. Test on a device.
- **Time limit.** None is documented. Do not assume a 3 GB job finishes. Design so that on expiry the remaining parts are already queued in a background session.

### C3. UIApplication.beginBackgroundTask
- It "requests additional background execution time". You must balance it with `endBackgroundTask`, or "the system kills the app". Call it early, not at the end of `applicationDidEnterBackground` ([doc](https://developer.apple.com/documentation/uikit/uiapplication/beginbackgroundtask(withname:expirationhandler:))). `backgroundTimeRemaining` is valid only after entering the background ([doc](https://developer.apple.com/documentation/uikit/uiapplication/backgroundtimeremaining)).
- **About 30 s:** this figure is Quinn's "UIApplication Background Task Notes" ([forum 85066](https://developer.apple.com/forums/thread/85066), as surfaced by search; I could not open the page itself because the forum rate-limited me). The figure is not in the API docs. Time is per app, not per task.
- DTS: a UIApplication background task makes sense with a **standard** session. With a background session you don't need one ([forum 806116](https://developer.apple.com/forums/thread/806116)).
- **Use it for:** finishing a file move or copy, flushing the part table, or writing the last part file before suspension. It cannot cover a 3 GB upload.

### C4. Live Activities and ActivityKit
- Start from the foreground with `Activity.request(attributes:content:pushType:)`, then update with `update(_:)` and end with `end(_:dismissalPolicy:)` ([Displaying live data with Live Activities](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities)).
  - Info.plist `NSSupportsLiveActivities = YES`, plus a widget extension.
  - Activities last up to 8 h, plus up to 4 h on the Lock Screen. Data is limited to 4 KB.
  - A Live Activity "can't access the network". Update it from the app via ActivityKit, or by ActivityKit push.
- **Updating from the background.** WWDC26 "Live Activities essentials" ([223](https://developer.apple.com/videos/play/wwdc2026/223/)) says updates come "either from the app when it's running or through push notifications in the background".
  - Local `update(_:)` needs your process running: in the foreground, under `beginBackgroundTask`, during a `BGContinuedProcessingTask`, or during a background-session wake.
  - While the app is suspended and nsurlsessiond uploads, there are no local updates. Only a server push (APNs) could update it. Your server knows part completions only at `complete`, unless S3 events are wired up.
- **Recommendation.** Under `BGContinuedProcessingTask` the system already provides a Live Activity with your title, subtitle and progress (C2). A custom ActivityKit activity adds effort and no extra survival. Consider it only for the "queued in the background session, app suspended" phase, with push. It is optional.

---

## D. Compressing and editing on the device

### D1. AVAssetExportSession
- **Modern API:**
  - `export(to:as:isolation:) async throws`, back-deployed to iOS 13 ([doc](https://developer.apple.com/documentation/avfoundation/avassetexportsession/export(to:as:isolation:))). Cancel by cancelling the Swift `Task`.
  - Progress comes from `states(updateInterval:)`, an `AsyncSequence<AVAssetExportSession.State>`, iOS 18+ ([doc](https://developer.apple.com/documentation/avfoundation/avassetexportsession/states(updateinterval:))).
- **Presets** ([Export presets](https://developer.apple.com/documentation/avfoundation/export-presets)):
  - H.264 sizes: `AVAssetExportPreset640x480`, `960x540`, `1280x720`, `1920x1080` and `3840x2160`.
  - HEVC: `AVAssetExportPresetHEVC1920x1080`, `HEVC3840x2160`, `HEVC7680x4320` and `HEVCHighestQuality`.
  - Quality presets: Low, Medium and Highest.
  - Others: `AVAssetExportPresetPassthrough` and `AVAssetExportPresetAppleM4A` (audio only).
  - **There is no HEVC 1280x720 preset.**
- **Size and duration:**
  - `estimatedOutputFileLength` and `maxDuration` are **deprecated in iOS 18**.
  - Use `estimateOutputFileLength(completionHandler:)` / `estimatedOutputFileLengthInBytes` (async) and `estimateMaximumDuration(completionHandler:)` ([class topics](https://developer.apple.com/documentation/avfoundation/avassetexportsession)).
  - `fileLengthLimit`: "the file length that the output… must not exceed" ([doc](https://developer.apple.com/documentation/avfoundation/avassetexportsession/filelengthlimit)). How the session meets the limit (truncation or bitrate) is not described, so it is **unverified**.
- **Trimming.** `timeRange` ([doc](https://developer.apple.com/documentation/avfoundation/avassetexportsession/timerange)).
- **Network optimisation.** `shouldOptimizeForNetworkUse` exists. It moves the movie atom to the front; the docs say only "optimize the movie for network use".
- **Resumable export** [iOS 27]: `configureForResumableExport()` returns `.resumable(isResumingFromPreviousState:)` or `.notResumable`. It uses `directoryForTemporaryFiles` to pick up partial results ([doc](https://developer.apple.com/documentation/avfoundation/avassetexportsession/configureforresumableexport())). This is valuable for long exports interrupted by expiry or termination.
- **Under BGContinuedProcessingTask:** yes. Apple's article lists "Exporting video" as the example task and the Journal app demo uses it for exports ([article](https://developer.apple.com/documentation/backgroundtasks/performing-long-running-tasks-on-ios-and-ipados), [WWDC25 227](https://developer.apple.com/videos/play/wwdc2025/227/)). Map `states` progress onto `task.progress`.
- **Time estimates.** Apple publishes **no** export time figures for 4K to 720p. Measure on target devices.

### D2. Selecting several ranges, crop and zoom
- **Several ranges.** `AVMutableComposition` (not deprecated). Insert several time ranges of the source tracks, then export the composition ([doc](https://developer.apple.com/documentation/avfoundation/avmutablecomposition)).
- **Crop and zoom.**
  - `AVMutableVideoComposition`, `AVMutableVideoCompositionLayerInstruction`, `setTransform(_:at:)` and `renderSize` are all **deprecated in iOS 26**.
  - Their replacements are `AVVideoComposition.Configuration` (with `renderSize`, `renderScale`, `instructions`, `frameDuration`, and so on) and `AVVideoCompositionLayerInstruction.Configuration` (with `setCropRectangle(_:at:)` and crop ramps), both iOS 26 ([Configuration](https://developer.apple.com/documentation/avfoundation/avvideocomposition/configuration), [layer instruction Configuration](https://developer.apple.com/documentation/avfoundation/avvideocompositionlayerinstruction/configuration)).
  - Set the result as `exportSession.videoComposition`.
- **Gotcha.** iPhone video carries a `preferredTransform` (rotation). Your composition must apply it, or portrait clips export sideways. This is standard AVFoundation behaviour; I did not re-verify the wording.

### D3. Audio only
- `AVAssetExportPresetAppleM4A` produces "an audio-only MPEG 4 Audio file" (preset list). The result is small, fast to produce, and good as SpeechAnalyzer input (E1).

### D4. Custom bitrate with AVAssetReader and AVAssetWriter
- To target 2 Mbps 720p HEVC: set `AVAssetWriterInput` output settings with `AVVideoCodecKey: AVVideoCodecType.hevc`, width and height, and `AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 2_000_000]` ([AVVideoAverageBitRateKey](https://developer.apple.com/documentation/avfoundation/avvideoaveragebitratekey), [hevc](https://developer.apple.com/documentation/avfoundation/avvideocodectype/hevc)). `AVOutputSettingsAssistant` can produce baseline dictionaries.
- **New Swift-concurrency writer API** (iOS 26): `AVAssetWriter.inputReceiver(for:)` returns `AVAssetWriterInput.SampleBufferReceiver`. There are also pixel-buffer and metadata receivers ([doc](https://developer.apple.com/documentation/avfoundation/avassetwriter/inputreceiver(for:))).
- **`AVAssetWritingPlanner`** [iOS 27]: an "incremental and resumable asset file writing session" that "can resume the writing from the last checkpoint" after the client was "terminated abruptly" ([doc](https://developer.apple.com/documentation/avfoundation/avassetwritingplanner)). It suits long custom transcodes under background limits.
- **VideoToolbox.** `VTCompressionSession` with `kVTCompressionPropertyKey_AverageBitRate` is the lower-level route ([doc](https://developer.apple.com/documentation/videotoolbox/kvtcompressionpropertykey_averagebitrate)). AVAssetWriter already uses the hardware encoder, so VideoToolbox is needed only for fine rate control. That AVAssetWriter is hardware-backed is a general statement I did not verify on a page.
- **Fragmented output.** `AVAssetWriter` supports fragmented and segmented output (`preferredOutputSegmentInterval`, `AVAssetWriterDelegate`) ([class topics](https://developer.apple.com/documentation/avfoundation/avassetwriter)). In principle you can produce upload-sized segments while encoding (pipelining encode, encrypt and upload). This is a design idea, not tested.

### D5. Thermal state and battery
- `ProcessInfo.thermalState`: `.nominal`, `.fair`, `.serious` or `.critical` ([doc](https://developer.apple.com/documentation/foundation/processinfo/thermalstate-swift.enum)). `isLowPowerModeEnabled` ([doc](https://developer.apple.com/documentation/foundation/processinfo/islowpowermodeenabled)).
- WWDC25 227 says thermal state and battery level inform background scheduling, and that the system may throttle or terminate heavy background work.
- **Policy:** pause the export at `.serious`, and offer "upload the original instead" in Low Power Mode.

---

## E. On-device intelligence

### E1. SpeechAnalyzer and SpeechTranscriber (iOS 26)
- **APIs:**
  - `SpeechAnalyzer` (an actor), `SpeechTranscriber(locale:preset:)` with `.transcription`, and `SpeechTranscriber.supportedLocale(equivalentTo:)`.
  - `AssetInventory.assetInstallationRequest(supporting:)` then `downloadAndInstall()`.
  - Analyse a file with `SpeechAnalyzer(inputAudioFile: AVAudioFile, modules:..., finishAfterFile:)` or `start(inputAudioFile:finishAfterFile:)`. Read `transcriber.results`, an `AsyncSequence` with `AttributedString` text ([SpeechAnalyzer](https://developer.apple.com/documentation/speech/speechanalyzer), [init](https://developer.apple.com/documentation/speech/speechanalyzer/init(inputaudiofile:modules:options:analysiscontext:finishafterfile:volatilerangechangedhandler:))).
  - `AssetInputSequenceProvider` [iOS 27] "reads from an audio file or asset" ([doc](https://developer.apple.com/documentation/speech/assetinputsequenceprovider)). On iOS 27 it may take a movie asset directly.
- **Long audio.** The model "is good for long-form and distant audio, such as lectures, meetings". It "operates outside of your application's memory space" and does not grow the app ([WWDC25 277](https://developer.apple.com/videos/play/wwdc2025/277/)).
- **Assets.**
  - Models download from Apple, are shared between apps, and the system updates them.
  - The app gets a limited number of locale reservations, managed with `reserve(locale:)` and `release(reservedLocale:)`.
  - The system may unsubscribe assets that have not been used for a while ([AssetInventory](https://developer.apple.com/documentation/speech/assetinventory)).
- **Device support.** Check `SpeechTranscriber.isAvailable` and `supportedLocales`. Fall back to `DictationTranscriber` ([SpeechTranscriber](https://developer.apple.com/documentation/speech/speechtranscriber)).
- **Gotchas.**
  - Whether `AVAudioFile` opens a `.mov` or `.mp4` container's audio track directly is **unverified**. The reliable path is an M4A export (D3), then `AVAudioFile`.
  - Running transcription under `BGContinuedProcessingTask` fits Apple's description of the task (CPU and ML work), but is **not specifically documented** for SpeechAnalyzer.

### E2. Foundation Models framework
- **On-device model** `SystemLanguageModel` (iOS 26). Check `availability`: `.unavailable(.deviceNotEligible / .modelNotReady / ...)`. It needs an Apple Intelligence device and region ([doc](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel)).
- **Model versions.** There are three: 26.0 to 26.3, 26.4, and 27.0. Prompts may need retuning (same doc).
- **Context.** "Apple's on-device foundation model has a context window of 4096 tokens per LanguageModelSession" ([TN3193](https://developer.apple.com/documentation/technotes/tn3193-managing-the-on-device-foundation-model-s-context-window)).
  - `contextSize` (back-deployed via 26.4) and `tokenCount(for:)` let you budget at runtime ([contextSize](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel/contextsize)). WWDC26 241 says to use them "to adapt your app to the hardware". The iOS 27 on-device size may differ from 4096, so read it, don't hard-code it.
- **Long transcripts.** TN3193 prescribes chunked summarisation: split the transcript, summarise each chunk in a **new session**, carry the previous summary forward, and repeat. That gives a summary, and **chapters** (generate a `@Generable` chapter list per chunk with timestamps taken from SpeechTranscriber's timed results).
- **Background.** `GenerationError.rateLimited`: "This error will only happen if your app is running in the background and exceeds the system defined rate limit" (iOS 26, deprecated in 27) ([doc](https://developer.apple.com/documentation/foundationmodels/languagemodelsession/generationerror/ratelimited(_:))). Do the debrief in the foreground, or tolerate the limit.
- **Images** [iOS 27]: `Attachment(cgImage)` inside `session.respond { ... }`. It accepts CGImage, CIImage, CVPixelBuffer and image URLs. "Perform image analysis with the on-device model first" ([Analyzing images with multimodal prompting](https://developer.apple.com/documentation/foundationmodels/analyzing-images-with-multimodal-prompting), [Attachment](https://developer.apple.com/documentation/foundationmodels/attachment), [WWDC26 241](https://developer.apple.com/videos/play/wwdc2026/241/)). "Larger images will consume more tokens".
- **`PrivateCloudComputeLanguageModel`** [iOS 27] has a 32,000-token context and needs an entitlement (WWDC26 241). It is **not on-device**: it runs on Apple's servers. That conflicts with this project's "on-device only" position, so treat it as out of scope unless the owner decides otherwise.

### E3. Vision on sampled frames
- **Frame sampling.** `AVAssetImageGenerator.images(for:)`, an async sequence, iOS 16+ ([doc](https://developer.apple.com/documentation/avfoundation/avassetimagegenerator/images(for:))). Use it for thumbnails and samples, for example one frame every N seconds.
- **Swift Vision API** (iOS 18+):
  - `GenerateImageFeaturePrintRequest`, for scene-change detection by distance between prints;
  - `RecognizeTextRequest`;
  - `ClassifyImageRequest`;
  - `DetectFaceRectanglesRequest`;
  - `CalculateImageAestheticsScoresRequest`, for picking a good thumbnail;
  - `RecognizeDocumentsRequest` (iOS 26).
  - Sources: [feature print](https://developer.apple.com/documentation/vision/generateimagefeatureprintrequest), [text](https://developer.apple.com/documentation/vision/recognizetextrequest), [documents](https://developer.apple.com/documentation/vision/recognizedocumentsrequest).
  - The older `VN…` classes (for example `VNGenerateImageFeaturePrintRequest`) still exist.
- Vision work is named as allowed in the background under `BGContinuedProcessingTask` ("image processing with Core Image, Vision, and Accelerate", from the article).

### E4. Understanding video directly
- I found **no Apple API that summarises or understands a video file directly**. The Foundation Models attachment docs list images (CGImage, CIImage, CVPixelBuffer, image URLs) and do not mention video. The nearest route is sampled frames as image attachments [iOS 27], plus the transcript. Treat "no video understanding API" as the finding, with the caveat that it rests on what I could not find.

### E5. Photos Background Resource Upload extension (iOS 26.1, noted for completeness)
- Extension point `com.apple.photos.background-upload`. On iOS 26.1 it uses the `PHBackgroundResourceUploadExtension` protocol, deprecated in 27; iOS 27 uses `PHBackgroundResourceUploadJobExtension`.
- Jobs: `PHAssetResourceUploadJobChangeRequest.creationRequestForJob(destination: URLRequest, resource:)` (iOS 26.4). The system enforces `jobLimit`. Jobs expose `responseHeaderFields` (lowercased) and `retry(destination:)`, which takes a **new destination** (for example a re-signed URL).
- Requirements:
  - Info.plist `BackgroundUploadURLBase`;
  - **full** library access;
  - `setUploadJobExtensionEnabled(true)`;
  - a physical device.
- Source: [Uploading asset resources in the background](https://developer.apple.com/documentation/photokit/uploading-asset-resources-in-the-background), [PHAssetResourceUploadJob](https://developer.apple.com/documentation/photos/phassetresourceuploadjob).
- **Why it does not fit:**
  - it uploads the Photos resource bytes as they are, with no client-side encryption hook documented;
  - one job equals one whole resource, which suggests a single PUT (S3 single PUT has a 5 GB limit, an S3 fact);
  - it is meant for backup;
  - it needs full library access.
- Interesting only if the product ever offers non-E2E backup.

---

## F. Maturity ladder

Each level builds on the previous one.

| Level | What it adds | Needs | Risk |
|---|---|---|---|
| **0. Browser (today)** | Nothing reliable. The page dies on lock, Photos transcoding hangs, the whole file sits in memory. | None | The failures already seen. |
| **1. Native intake + foreground upload** | PhotosPicker `.current` + `FileRepresentation` copied into the container, with a disk check (A1, A7). Per-part encryption from a `FileHandle`, 10 MiB at a time, so memory is bounded. Standard `URLSession` `uploadTask(with:fromFile:)` (or from data) with 3 to 6 parts in parallel, ETags in a persisted table, then `complete`. `beginBackgroundTask` around the copy and the last writes. | No entitlements. `UIFileSharingEnabled` not needed. | Locking the phone stops the upload after about 30 s. The part table makes it **resumable by hand** on reopen, provided the URLs are not expired. |
| **2. Survives lock: BGContinuedProcessingTask** | The user taps Upload, the app submits a continued task (identifier `bundle.upload.*`) and does encryption and upload in process, with progress = bytes acknowledged. The system Live Activity shows progress and offers cancel (C2). | Info.plist `BGTaskSchedulerPermittedIdentifiers` with a wildcard. iOS 26+. User-initiated only (App Review and system policy). Possibly `UIBackgroundModes` (unverified). | The task can be expired under resource pressure or cancelled by the user, and force-quit cancels it silently. No documented time limit. Progress must keep moving. |
| **3. Out-of-process durability: background URLSession** | Encrypted part files are written to the container (all at once, or a window), with one background-session task per part and `taskDescription` = `uploadId:part`. Reconcile on relaunch and in `handleEventsForBackgroundURLSession`. ETag from `HTTPURLResponse`, with ListParts as fallback. Combine with level 2: produce parts under the continued task and enqueue each as it is written (the DTS pattern). | No background mode. Disk for the part files. **Server: an endpoint to re-sign parts** (strongly recommended; the 3600 s limit otherwise breaks discretionary and retried tasks). | Latency: the system may defer to Wi-Fi and power. The rate limiter grows with each background wake. About 300 tasks is fine; larger parts would be better. Force-quit cancels everything. |
| **4. On-device reduction before upload** | Offer "Original" or "Smaller" (720p H.264 preset, or 1080p HEVC; 2 Mbps 720p HEVC via AVAssetWriter), trim with `timeRange`, several ranges with `AVMutableComposition`, crop with `AVVideoComposition.Configuration`. All run under the continued task, with export progress mapped into it. Resumable export [iOS 27]. Thermal and Low Power policy. | Optional Background GPU Access entitlement. | Time and battery for 4K (no Apple figures: measure). Deprecated composition APIs. Doubled disk use during export. |
| **5. On-device understanding** | Audio export to M4A, SpeechAnalyzer transcript (locale assets via AssetInventory), chunked Foundation Models summary and chapters (4096-token sessions), thumbnails with `AVAssetImageGenerator`, scene changes with feature prints, OCR on frames; iOS 27 adds image attachments to the model. Upload the transcript, summary and thumbnails first (small), then the video. | Apple Intelligence device for Foundation Models. A speech locale reservation. | Model availability varies. Background rate limits on Foundation Models. Model versions change output. |
| **6. Polish and integrations** | Share extension that moves the file into the app group and queues a job (A5). iPad drag and drop (A6). Files import (A4). PhotoKit `writeData` route for originals and iCloud progress, with authorisation (A2). Optional custom Live Activity with push for the suspended phase (C4). Pipelined encode, encrypt and upload with `AVAssetWriter` segments or `AVAssetWritingPlanner` [iOS 27]. | App Groups entitlement. `NSPhotoLibraryUsageDescription`. `NSSupportsLiveActivities` plus a widget extension. APNs for push. | More targets and review surface. Extension memory limits (undocumented number). |

### Cross-cutting recommendations for the strategy
1. **Per-part encryption** (one AES-GCM message per part; nonce and AAD bound to file ID, part index and a last-part flag). It is required by the platform for any level above 1: no streaming GCM in CryptoKit, and file-only background uploads.
2. **Server changes worth asking for:**
   - re-sign a part at any time;
   - optionally larger parts (S3 allows up to 5 GiB per part; fewer, larger tasks suit iOS);
   - longer URL lifetime.
3. **Never lose a recording.** The original stays in the app container until `complete` succeeds and the vault commit is recorded. The part table and upload ID are persisted before the first PUT.
4. **Test on device:**
   - background-session delegate delivery under a continued task;
   - `HTTPURLResponse` ETag after a background relaunch;
   - behaviour after force-quit;
   - lock-screen runs at 3 GB on cellular and on Wi-Fi.

---

## Unverified items (consolidated)
- The ~120 MB share extension memory limit (Apple says only "significantly lower").
- Whether `BGContinuedProcessingTask` needs a `UIBackgroundModes` entry. Its maximum run time and its concurrency limit.
- Whether background `URLSession` delegate callbacks keep arriving while the app is kept alive by a continued task. Whether the 30 s failure in forum 796915 came from the SDK or the API combination.
- Whether `taskDescription` persistence across relaunch, and the availability of `HTTPURLResponse` headers for background upload tasks after relaunch, are documented (both are standard practice).
- That the download-focused rate-limiter text applies to upload tasks the same way.
- How many background tasks nsurlsessiond runs at once. Which HTTP version S3 negotiates.
- `fileLengthLimit` behaviour. `AVAudioFile` opening movie containers directly.
- Drag from Photos, and limited-library fetch of PhotosPicker selections.
- The exact wildcard plist string format (from the transcript, not shown in code).
- Any Apple time estimate for 4K exports (none found).
- The on-device context size in iOS 27 (read `contextSize`).
- The absence of a video-understanding API rests on not finding one.
- The forum page for "iOS Background Execution Limits" (685525) and "Moving to Fewer, Larger Transfers" (14853) could not be opened (rate-limited). They are cited only by name.
