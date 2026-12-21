import SwiftUI

struct NetFile: Identifiable {
    let id = UUID()
    let name: String
    let sizeText: String
    let timeText: String
}

struct ContentView: View {
    @AppStorage("serverUrl") private var serverUrl = "https://huxiao-speedtest.go.altare.global/"
    @AppStorage("password") private var password = ""
    @State private var files: [NetFile] = []
    @State private var status = "未登录"
    @State private var search = ""
    @State private var loggedIn = false
    @State private var cookie = ""
    @State private var showSettings = false
    @State private var tab = 0

    var filtered: [NetFile] {
        search.isEmpty ? files : files.filter { $0.name.lowercased().contains(search.lowercased()) }
    }
    var images: [NetFile] {
        files.filter { ["jpg","jpeg","png","gif","webp"].contains(($0.name as NSString).pathExtension.lowercased()) }
    }

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                List {
                    Section {
                        Text(status).font(.footnote).foregroundStyle(.secondary)
                        TextField("搜索文件名", text: $search)
                    }
                    ForEach(filtered) { f in
                        HStack {
                            Text(icon(f.name))
                            VStack(alignment: .leading) {
                                Text(f.name).lineLimit(2)
                                Text("\(f.sizeText) · \(f.timeText)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions {
                            Button("删除", role: .destructive) { delete(f) }
                        }
                    }
                }
                .navigationTitle("☁️ 虎啸网盘")
                .toolbar {
                    Button("刷新") { Task { await refresh() } }
                }
                .refreshable { await refresh() }
            }
            .tabItem { Label("全部", systemImage: "folder") }.tag(0)

            NavigationStack {
                List(images) { f in Text("🖼️ \(f.name)") }
                    .navigationTitle("图片")
            }
            .tabItem { Label("图片", systemImage: "photo") }.tag(1)

            NavigationStack {
                Form {
                    Section("服务器") {
                        TextField("服务器地址", text: $serverUrl)
                        SecureField("网盘密码", text: $password)
                        Button("登录并刷新") { Task { await login() } }
                    }
                    Section("关于") {
                        Text("虎啸网盘 iOS v1.0")
                        Text(serverUrl).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .navigationTitle("设置")
            }
            .tabItem { Label("设置", systemImage: "gear") }.tag(2)
        }
        .task { if !password.isEmpty { await login() } }
    }

    func icon(_ name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "jpg","jpeg","png","gif","webp": return "🖼️"
        case "mp4","mkv","mov": return "🎬"
        case "zip","rar","7z": return "🗜️"
        case "pdf": return "📕"
        case "mp3","flac": return "🎵"
        default: return "📄"
        }
    }

    func base() -> String { serverUrl.hasSuffix("/") ? serverUrl : serverUrl + "/" }

    func login() async {
        status = "登录中…"
        var req = URLRequest(url: URL(string: base())!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let pw = password.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? password
        req.httpBody = "login=1&password=\(pw)".data(using: .utf8)
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse,
               let setCookie = http.value(forHTTPHeaderField: "Set-Cookie") {
                cookie = String(setCookie.split(separator: ";").first ?? "")
            }
            loggedIn = true
            await refresh()
        } catch {
            status = "登录失败：\(error.localizedDescription)"
        }
    }

    func refresh() async {
        var req = URLRequest(url: URL(string: base())!)
        if !cookie.isEmpty { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            let html = String(data: data, encoding: .utf8) ?? ""
            files = parse(html)
            status = files.isEmpty ? "暂无文件或未登录" : "共 \(files.count) 个文件"
        } catch {
            status = "加载失败：\(error.localizedDescription)"
        }
    }

    func parse(_ html: String) -> [NetFile] {
        var result: [NetFile] = []
        let pattern = #"<td><a href="\?dl=([^"]+)">[^<]*</a></td><td>([^<]*)</td><td>([^<]*)</td>"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return result }
        let ns = html as NSString
        for m in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: m.range(at: 1)).removingPercentEncoding ?? ""
            result.append(NetFile(name: name,
                                  sizeText: ns.substring(with: m.range(at: 2)),
                                  timeText: ns.substring(with: m.range(at: 3))))
        }
        return result
    }

    func delete(_ f: NetFile) {
        Task {
            var req = URLRequest(url: URL(string: base())!)
            req.httpMethod = "POST"
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            if !cookie.isEmpty { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
            let name = f.name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? f.name
            req.httpBody = "delete=\(name)".data(using: .utf8)
            _ = try? await URLSession.shared.data(for: req)
            await refresh()
        }
    }
}
