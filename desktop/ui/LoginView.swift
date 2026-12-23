import AppKit
import SwiftUI
import WebKit

struct LoginView: View {
    @ObservedObject var store: AppStore
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focusedField: Field?
    @State private var showPassword = false

    private enum Field: Hashable {
        case username
        case password
        case captcha
    }

    var body: some View {
        ZStack {
            CampusTheme.bg(scheme).ignoresSafeArea()

            ScrollView(.vertical, showsIndicators: false) {
                VStack {
                    card
                }
                .frame(maxWidth: .infinity, minHeight: 560)
                .padding(28)
            }
        }
        .sheet(isPresented: $store.showSSOSheet) {
            SSOLoginSheet(isPresented: $store.showSSOSheet) { cookies in
                await store.completeSSOLogin(cookies: cookies)
            }
        }
    }

    private var card: some View {
        VStack(spacing: 0) {
            // Brand emblem
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(CampusTheme.accent(scheme))
                    .frame(width: 58, height: 58)
                Image(systemName: "graduationcap")
                    .font(.system(size: 25, weight: .medium))
                    .foregroundStyle(Color.white)
            }
            .padding(.bottom, 18)

            Text("校园余额")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(CampusTheme.ink(scheme))
                .padding(.bottom, 26)

            VStack(alignment: .leading, spacing: 16) {
                // Username
                VStack(alignment: .leading, spacing: 7) {
                    Text("学号 / 工号")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(CampusTheme.ink(scheme))
                    TextField("请输入学号或工号", text: $store.username)
                        .focused($focusedField, equals: .username)
                        .modifier(SoftInputFieldStyle(focused: focusedField == .username, cornerRadius: 24, height: 48))
                        .onSubmit { focusedField = .password }
                }

                // Password
                VStack(alignment: .leading, spacing: 7) {
                    Text("密码")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(CampusTheme.ink(scheme))
                    HStack(spacing: 6) {
                        Group {
                            if showPassword {
                                TextField("请输入密码", text: $store.password)
                            } else {
                                SecureField("请输入密码", text: $store.password)
                            }
                        }
                        .textFieldStyle(.plain)
                        .font(.system(size: 14.5))
                        .foregroundStyle(CampusTheme.ink(scheme))
                        .focused($focusedField, equals: .password)
                        .onSubmit {
                            if store.loginChallenge?.required == true {
                                focusedField = .captcha
                            } else {
                                Task { await store.submitPasswordLogin() }
                            }
                        }

                        Button {
                            showPassword.toggle()
                        } label: {
                            Image(systemName: showPassword ? "eye.slash" : "eye")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(CampusTheme.muted(scheme))
                                .frame(width: 32, height: 32)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .noFocusOutline()
                        .help(showPassword ? "隐藏密码" : "显示密码")
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, 8)
                    .frame(height: 48)
                    .background(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .fill(focusedField == .password ? CampusTheme.focusFill(scheme) : CampusTheme.side(scheme).opacity(scheme == .dark ? 0.75 : 0.6))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .strokeBorder(CampusTheme.line(scheme), lineWidth: 1)
                    )
                    .animation(.easeOut(duration: 0.16), value: focusedField == .password)
                }

                // CAPTCHA (shown only when school requires it)
                if let challenge = store.loginChallenge, challenge.required {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("验证码")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(CampusTheme.ink(scheme))
                        HStack(spacing: 10) {
                            TextField("请输入验证码", text: $store.captchaCode)
                                .focused($focusedField, equals: .captcha)
                                .modifier(SoftInputFieldStyle(focused: focusedField == .captcha, cornerRadius: 24, height: 48))
                                .onSubmit { Task { await store.submitPasswordLogin() } }

                            Button {
                                Task {
                                    await store.preloadLoginChallenge(silent: false)
                                    focusedField = .captcha
                                }
                            } label: {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color.white)
                                    if store.loadingChallenge {
                                        ProgressView()
                                            .controlSize(.small)
                                    } else if let data = challenge.imageData, let nsImage = NSImage(data: data) {
                                        Image(nsImage: nsImage)
                                            .resizable()
                                            .interpolation(.high)
                                            .scaledToFit()
                                            .padding(4)
                                    } else {
                                        Text("重新加载")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(Color(hex: 0x18212F))
                                    }
                                }
                                .frame(width: 118, height: 48)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(CampusTheme.line(scheme), lineWidth: 1)
                                )
                            }
                            .buttonStyle(PressSpringButtonStyle(scale: 0.97))
                            .noFocusOutline()
                            .disabled(store.loadingChallenge || store.loggingIn)
                            .help("点击刷新验证码")
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                // Options
                VStack(alignment: .leading, spacing: 11) {
                    SoftCheckbox(isOn: $store.networkSamePassword, label: "校园网使用相同密码")
                    SoftCheckbox(isOn: $store.autoLogin, label: "保存密码，自动重新登录")
                }
                .padding(.top, 4)
                .padding(.bottom, 6)

                // Submit button
                Button {
                    Task { await store.submitPasswordLogin() }
                } label: {
                    HStack(spacing: 8) {
                        if store.loggingIn {
                            ProgressView()
                                .controlSize(.small)
                                .tint(CampusTheme.primaryButtonInk(scheme))
                            Text(store.loginInfo.isEmpty ? "登录中…" : store.loginInfo)
                        } else {
                            Text("登录")
                            Image(systemName: "arrow.right")
                                .font(.system(size: 13.5, weight: .semibold))
                        }
                    }
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(CampusTheme.primaryButtonInk(scheme))
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(
                        Capsule()
                            .fill(CampusTheme.primaryButton(scheme).opacity(store.loggingIn ? 0.72 : 1))
                    )
                }
                .buttonStyle(PressSpringButtonStyle(scale: 0.98))
                .noFocusOutline()
                .disabled(store.loggingIn)

                if !store.loginError.isEmpty {
                    Text(store.loginError)
                        .font(.system(size: 12.5))
                        .foregroundStyle(CampusTheme.error(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                } else if !store.loginInfo.isEmpty && !store.loggingIn {
                    Text(store.loginInfo)
                        .font(.system(size: 12.5))
                        .foregroundStyle(CampusTheme.muted(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // Divider
            HStack(spacing: 12) {
                Rectangle().fill(CampusTheme.line(scheme)).frame(height: 1)
                Text("其他登录方式")
                    .font(.system(size: 12))
                    .foregroundStyle(CampusTheme.muted(scheme))
                    .fixedSize()
                Rectangle().fill(CampusTheme.line(scheme)).frame(height: 1)
            }
            .padding(.vertical, 22)

            // School SSO button
            Button {
                store.showSSOSheet = true
            } label: {
                HStack(spacing: 6) {
                    Text("打开学校统一认证")
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(CampusTheme.ink(scheme))
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(Capsule().fill(Color.clear))
                .overlay(Capsule().strokeBorder(CampusTheme.line(scheme), lineWidth: 1))
            }
            .buttonStyle(PressSpringButtonStyle(scale: 0.98))
            .noFocusOutline()
            .disabled(store.loggingIn)
        }
        .padding(34)
        .frame(maxWidth: 420)
        .background(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(CampusTheme.panel(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(CampusTheme.line(scheme), lineWidth: 1)
        )
        .animation(.easeOut(duration: 0.22), value: store.loginChallenge?.required)
        .animation(.easeOut(duration: 0.18), value: store.loginError)
    }
}

private struct SoftCheckbox: View {
    @Binding var isOn: Bool
    let label: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                isOn.toggle()
            }
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .fill(isOn ? CampusTheme.accent(scheme) : Color.clear)
                        .frame(width: 18, height: 18)
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .strokeBorder(isOn ? CampusTheme.accent(scheme) : CampusTheme.line(scheme), lineWidth: 1.5)
                        .frame(width: 18, height: 18)
                    if isOn {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(CampusTheme.onAccent(scheme))
                    }
                }
                Text(label)
                    .font(.system(size: 13.5))
                    .foregroundStyle(CampusTheme.ink(scheme))
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .noFocusOutline()
    }
}

// Isolated ephemeral WKWebView strictly for official BUAA SSO web authentication.
struct SSOLoginSheet: View {
    @Binding var isPresented: Bool
    let onComplete: ([[String: String]]) async -> Bool
    @Environment(\.colorScheme) private var scheme
    @State private var loading = true

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("学校统一认证")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(CampusTheme.ink(scheme))
                if loading {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.leading, 6)
                }
                Spacer()
                Button("取消") {
                    isPresented = false
                }
                .buttonStyle(PillButtonStyle())
                .noFocusOutline()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(CampusTheme.panel(scheme))

            Divider()

            SSOWebView(isLoading: $loading, onComplete: onComplete)
        }
        .frame(width: 820, height: 640)
    }
}

private struct SSOWebView: NSViewRepresentable {
    @Binding var isLoading: Bool
    let onComplete: ([[String: String]]) async -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(isLoading: $isLoading, onComplete: onComplete)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        if let url = URL(string: "https://www.cc-pay.cn/login?channel=BUAASSO") {
            web.load(URLRequest(url: url))
        }
        return web
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        @Binding var isLoading: Bool
        let onComplete: ([[String: String]]) async -> Bool
        private var completing = false

        init(isLoading: Binding<Bool>, onComplete: @escaping ([[String: String]]) async -> Bool) {
            _isLoading = isLoading
            self.onComplete = onComplete
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            isLoading = true
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }
            let allowedHosts = ["www.cc-pay.cn", "pass.cc-pay.cn", "mall.cc-pay.cn", "sso.buaa.edu.cn"]
            if url.scheme == "https", let host = url.host?.lowercased(), allowedHosts.contains(host) {
                decisionHandler(.allow)
            } else if url.scheme == "about" {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
                if url.scheme == "https" {
                    NSWorkspace.shared.open(url)
                }
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading = false
            guard !completing,
                  let host = webView.url?.host?.lowercased(),
                  ["www.cc-pay.cn", "pass.cc-pay.cn", "mall.cc-pay.cn"].contains(host) else {
                return
            }
            completing = true
            let attemptedURL = webView.url
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self else { return }
                let allowed = Set(["cc-pay.cn", "www.cc-pay.cn", "pass.cc-pay.cn", "mall.cc-pay.cn", "sso.buaa.edu.cn"])
                let values: [[String: String]] = cookies
                    .filter { allowed.contains($0.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()) }
                    .map { ["name": $0.name, "value": $0.value, "domain": $0.domain, "path": $0.path] }
                Task { @MainActor in
                    let ok = await self.onComplete(values)
                    if !ok {
                        self.completing = false
                        if webView.url != attemptedURL {
                            self.webView(webView, didFinish: nil)
                        }
                    }
                }
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            isLoading = false
        }
    }
}
