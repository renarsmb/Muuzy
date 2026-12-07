import SwiftUI
import WebKit

@MainActor
final class MusicDownloadBrowser: NSObject, ObservableObject, WKNavigationDelegate {
    private final class Transfer {
        let download: WKDownload
        let filename: String
        let location: URL
        var backgroundTask: UIBackgroundTaskIdentifier = .invalid

        init(download: WKDownload, filename: String, location: URL) {
            self.download = download
            self.filename = filename
            self.location = location
        }
    }

    @Published private(set) var downloadCount = 0
    @Published private(set) var pageError = false
    var onDownload: ((URL, String, @escaping () -> Void) -> Void)?
    var onFailure: ((String) -> Void)?
    private var transfers: [ObjectIdentifier: Transfer] = [:]

    private(set) lazy var webView: WKWebView = {
        let view = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        view.navigationDelegate = self
        return view
    }()

    func open(_ input: String) {
        let address = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else { return }
        let string = address.contains("://") ? address : "https://" + address
        guard let url = URL(string: string), url.scheme?.lowercased() == "https", url.host != nil else {
            pageError = true
            return
        }
        pageError = false
        webView.load(URLRequest(url: url))
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download)
        } else if navigationAction.targetFrame == nil, navigationAction.navigationType == .linkActivated {
            webView.load(navigationAction.request)
            decisionHandler(.cancel)
        } else {
            let allowed = ["https", "about", "blob", "data"].contains(navigationAction.request.url?.scheme ?? "")
            decisionHandler(allowed ? .allow : .cancel)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let response = navigationResponse.response
        if Self.audioExtension(filename: response.suggestedFilename ?? "", response: response) != nil {
            decisionHandler(.download)
        } else {
            decisionHandler(navigationResponse.canShowMIMEType ? .allow : .cancel)
        }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { pageError = true }
    }

    private static func audioExtension(filename: String, response: URLResponse) -> String? {
        let ext = (filename as NSString).pathExtension.lowercased()
        if ["mp3", "m4a", "aac", "wav", "flac", "caf", "aiff", "aif"].contains(ext) { return ext }
        switch response.mimeType?.lowercased() {
        case "audio/mpeg", "audio/mp3": return "mp3"
        case "audio/mp4", "audio/x-m4a": return "m4a"
        case "audio/aac": return "aac"
        case "audio/wav", "audio/x-wav": return "wav"
        case "audio/flac", "audio/x-flac": return "flac"
        default: return nil
        }
    }
}

extension MusicDownloadBrowser: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        guard let ext = Self.audioExtension(filename: suggestedFilename, response: response) else {
            completionHandler(nil)
            onFailure?(suggestedFilename)
            return
        }
        let key = ObjectIdentifier(download)
        let location = URL.temporaryDirectory.appending(component: UUID().uuidString + "." + ext)
        let transfer = Transfer(download: download, filename: suggestedFilename, location: location)
        transfer.backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Save browser audio") { [weak self, weak transfer] in
            Task { @MainActor in
                guard let transfer else { return }
                self?.endBackgroundTask(transfer)
            }
        }
        transfers[key] = transfer
        completionHandler(location)
        downloadCount += 1
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let transfer = transfers.removeValue(forKey: ObjectIdentifier(download)) else { return }
        guard let onDownload else {
            try? FileManager.default.removeItem(at: transfer.location)
            endBackgroundTask(transfer)
            return
        }
        onDownload(transfer.location, transfer.filename) { self.endBackgroundTask(transfer) }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let transfer = transfers.removeValue(forKey: ObjectIdentifier(download)) else { return }
        try? FileManager.default.removeItem(at: transfer.location)
        onFailure?(transfer.filename)
        endBackgroundTask(transfer)
    }

    private func endBackgroundTask(_ transfer: Transfer) {
        if transfer.backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(transfer.backgroundTask)
            transfer.backgroundTask = .invalid
        }
    }
}

struct MusicDownloadBrowserView: View {
    @ObservedObject var browser: MusicDownloadBrowser
    @Environment(\.dismiss) private var dismiss
    @FocusState private var addressFocused: Bool
    @State private var address = ""

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Button("Back", systemImage: "chevron.left") { browser.webView.goBack() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(PlayerGlassButtonStyle())
                TextField("Website address", text: $address)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($addressFocused)
                    .onSubmit { open(address) }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .playerGlass(cornerRadius: 22)
                Button("Done") { dismiss() }
                    .buttonStyle(PlayerGlassButtonStyle())
            }
            HStack {
                Button("SpotiDownloader") { open("https://spotidownloader.com") }
                Button("YTMP3") { open("https://ytmp3.cc") }
            }
            .buttonStyle(PlayerGlassButtonStyle())

            if browser.pageError {
                Text("Couldn’t open that page. Check the address and your connection.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            BrowserSurface(browser: browser)
                .clipShape(RoundedRectangle(cornerRadius: 20))
        }
        .padding()
        .background { PlayerGlassBackdrop().ignoresSafeArea() }
        .presentationDragIndicator(.visible)
    }

    private func open(_ url: String) {
        address = url
        addressFocused = false
        browser.open(url)
    }

    private struct BrowserSurface: UIViewRepresentable {
        let browser: MusicDownloadBrowser

        func makeUIView(context: Context) -> WKWebView { browser.webView }
        func updateUIView(_ uiView: WKWebView, context: Context) {}
    }
}
