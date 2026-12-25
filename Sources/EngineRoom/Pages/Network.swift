//  Network.swift
//  Traffic, every open connection, and the doors that are waiting to be knocked on.

import AppKit
import EngineC

enum Service {
    private static let known: [Int: String] = [20: "FTP", 21: "FTP", 22: "SSH", 25: "Mail", 53: "Name lookup", 67: "DHCP", 68: "DHCP", 80: "Web, not encrypted", 88: "Kerberos", 110: "Mail", 123: "Clock setting", 137: "Windows names", 138: "Windows names", 143: "Mail", 443: "Web", 445: "File sharing", 465: "Mail", 500: "VPN", 548: "File sharing, AFP", 587: "Mail", 631: "Printing", 853: "Private name lookup",
        993: "Mail", 995: "Mail", 1883: "MQTT", 1900: "Device discovery", 2049: "File sharing, NFS", 3000: "Development server", 3283: "Remote Desktop", 3306: "MySQL", 3478: "Calls", 3689: "Music sharing", 4500: "VPN", 5000: "AirPlay", 5173: "Vite development server", 5222: "Chat", 5223: "Apple notifications", 5228: "Google notifications", 5353: "Local names", 5432: "PostgreSQL", 5900: "Screen Sharing",
        6379: "Redis", 7000: "AirPlay", 8000: "Web server", 8080: "Web server", 8188: "ComfyUI", 8443: "Web server", 8888: "Jupyter", 9000: "Web server", 9090: "Web server", 11434: "Ollama", 27017: "MongoDB", 41641: "Tailscale", 51820: "WireGuard"]
    private static var looked: [Int: String] = [:]
    static func name(_ port: Int, tcp: Bool) -> String {
        if let k = known[port] { return k }; if port > 1023 || port <= 0 { return "" }                    // higher numbers are registered too, but hardly ever used for what the register says
        if let l = looked[port * 2 + (tcp ? 1 : 0)] { return l }
        let n = getservbyport(Int32(UInt16(port).bigEndian), tcp ? "tcp" : "udp").map { String(cString: $0.pointee.s_name) } ?? ""; looked[port * 2 + (tcp ? 1 : 0)] = n; return n
    }
}

/// Names for addresses. Only asked for when the user switches it on, because each question goes to the network's name server.
final class Hosts {
    static let shared = Hosts()
    var on = false
    private var names: [String: String] = [:], asked = Set<String>(), waiting = 0
    private let queue = DispatchQueue(label: "engine.hosts", qos: .utility, attributes: .concurrent), gate = DispatchSemaphore(value: 4)
    func name(_ ip: String) -> String? {
        guard on, !ip.isEmpty else { return nil }; if let n = names[ip] { return n.isEmpty ? nil : n }
        guard waiting < 64, asked.insert(ip).inserted else { return nil }; waiting += 1
        queue.async { [self] in
            gate.wait(); defer { gate.signal() }; var hints = addrinfo(), list: UnsafeMutablePointer<addrinfo>?, host = [CChar](repeating: 0, count: 1025), out = ""
            hints.ai_flags = AI_NUMERICHOST
            if getaddrinfo(ip, nil, &hints, &list) == 0, let a = list { if getnameinfo(a.pointee.ai_addr, a.pointee.ai_addrlen, &host, 1025, nil, 0, NI_NAMEREQD) == 0 { out = String(cString: host) }; freeaddrinfo(list) }
            DispatchQueue.main.async { self.names[ip] = out; self.waiting -= 1 }
        }
        return nil
    }
}

final class NetworkPage: ScrollPage {
    private let readout = Readout(), list = TopList(.network, rows: 6, title: "Using it most"), links = Lines("Ways in and out", none: "Not connected"), head = SectionHead("Connections")
    private let chart = TimeChart("Traffic", .mirrored, who: .network, [.init(name: "Received", series: .netIn, color: { P.hue(.network) }), .init(name: "Sent", series: .netOut, color: { P.deep(.network) })])
    private let table = DataTable<Connection>(NetworkPage.columns(compact: false), sort: "rate") { Int64(bitPattern: $0.id) }
    private lazy var names: PlateButton = { let b = PlateButton("Look up names", glyph: "square") { [weak self] in Hosts.shared.on.toggle(); self?.names.needsDisplay = true; self?.tick() }; b.ticked = { Hosts.shared.on }; return b }()
    private let search = SearchBox("App, address or port"); private var query = "", addresses: [String: [String]] = [:], looked = 0.0
    override var needs: Sampler.Needs { [.sockets] }
    override var tools: [(NSView, CGFloat)] { [(names, 140), (search, 200)] }

    static func columns(compact: Bool) -> [Column<Connection>] {
        func app(_ c: Connection) -> Entity? { let p = Store.shared.procs[c.pid]; return p?.group.map { $0.system ? p! : $0 } ?? p }
        func far(_ c: Connection) -> String { c.listening ? "Waiting for connections" : c.raddr.isEmpty ? "Open to replies" : Hosts.shared.name(c.raddr) ?? c.raddr }
        func service(_ c: Connection) -> String { let ours = c.listening || c.rport == 0 || c.incoming, p = ours ? c.lport : c.rport, n = Service.name(p, tcp: c.tcp), m = !c.listening && n.isEmpty ? Service.name(ours ? c.rport : c.lport, tcp: c.tcp) : n; return !m.isEmpty ? m : p > 0 ? "Port \(p)" : "" }
        func more(_ c: Connection) -> String { [c.incoming ? "incoming" : "", c.count > 1 ? c.raddr.isEmpty ? "\(c.count) times" : "\(c.count) connections" : ""].filter { !$0.isEmpty }.joined(separator: ", ") }
        func words(_ s: String) -> String { ["Established": "Connected", "Listen": "Waiting", "CloseWait": "Other end closed", "TimeWait": "Closing", "FinWait1": "Closing", "FinWait2": "Closing", "SynSent": "Trying to connect", "LastAck": "Closing", "Closed": "Closed"][s] ?? s }
        let name = Column<Connection>(id: "app", title: "App", width: 200, minWidth: 130, align: .left, cell: { Cell(app($0)?.name ?? $0.process) }, key: { .text((app($0)?.name ?? $0.process).lowercased()) }, draw: { c, r, x, ink, dim, _ in
            let f = Type.text(12.5), e = app(x); if let e { c.icon(e, in: CGRect(x: r.minX + 1, y: r.midY - 8.5, width: 17, height: 17), ink: dim) } else { Glyph.draw(c, "square.dashed", center: CGPoint(x: r.minX + 9.5, y: r.midY), size: 12, dim) }; c.text(e?.name ?? x.process, f, ink, x: r.minX + 25, y: CGContext.middle(f, r.midY), max: r.width - 32) }, ascendingFirst: true)
        let addr = Column<Connection>(id: "far", title: compact ? "Connected to" : "Other end", width: compact ? 150 : 230, minWidth: 100, align: .left, cell: { Cell([far($0), more($0), service($0)].filter { !$0.isEmpty }.joined(separator: ", ")) }, key: { .text(far($0).lowercased()) }, draw: { c, r, x, ink, dim, _ in
            let f = Type.text(12), y = CGContext.middle(f, r.midY), pad: CGFloat = compact ? 0 : 10, t = far(x), w = c.text(t, f, x.listening || x.raddr.isEmpty ? dim : ink, x: r.minX + pad, y: y, max: r.width - pad - 4, middle: true)
            let side = [compact ? service(x) : "", more(x)].filter { !$0.isEmpty }.joined(separator: ", "); if r.width - pad - w > 46 { c.text(side, Type.text(11), dim, x: r.minX + pad + w + 8, y: y, max: r.width - pad - w - 12) } }, ascendingFirst: true, grow: compact ? 0 : 150)
        func rate(_ id: String, _ t: String, _ w: CGFloat, _ v: @escaping (Connection) -> Float) -> Column<Connection> { Column(id: id, title: t, width: w, cell: { let q = v($0); return Cell(Fmt.rate(q), q < 50 ? .faint : .normal) }, key: { .number(Double(v($0))) }, heat: { CGFloat(sqrt(min(v($0) / 2e7, 1))) }, resource: .network) }
        func size(_ id: String, _ t: String, _ v: @escaping (Connection) -> UInt64) -> Column<Connection> { Column(id: id, title: t, width: 78, cell: { Cell(Fmt.storage(v($0)), v($0) == 0 ? .faint : .normal) }, key: { .number(Double(v($0))) }) }
        if compact { return [addr, rate("rate", "Now", 72) { $0.inRate + $0.outRate }, size("total", "So far") { $0.rx + $0.tx }] }
        return [name, addr, Column(id: "service", title: "For", width: 130, align: .left, cell: { Cell(service($0), .dim) }, key: { .text(service($0).lowercased()) }, ascendingFirst: true),
                Column(id: "state", title: "State", width: 118, align: .left, cell: { Cell($0.tcp ? words($0.state) : "UDP", .dim) }, key: { .text($0.tcp ? words($0.state) : "UDP") }, ascendingFirst: true),
                rate("rate", "Now", 80) { $0.inRate + $0.outRate }, size("rx", "Received") { $0.rx }, size("tx", "Sent") { $0.tx },
                Column(id: "rtt", title: "Delay", width: 66, cell: { Cell($0.rtt > 0 ? "\(Fmt.fix(Double($0.rtt), $0.rtt < 10 ? 1 : 0)) ms" : "–", $0.rtt > 0 ? .normal : .faint) }, key: { .number(Double($0.rtt)) }, help: "How long a message takes there and back")]
    }
    override func build() {
        super.build(); chart.least = 50_000; chart.format = { Fmt.rate($0) }; table.droppable = ["state", "rtt", "tx", "rx", "service"]; table.emptyText = "No connections match"; table.roomy = 230
        canvas.add(readout, chart, list, links, head, table); list.onPick = { [weak self] in self?.shell.inspect($0) }
        table.onSort = { [weak self] in self?.tick() }; table.onOpen = { [weak self] c in if let p = Store.shared.procs[c.pid] { self?.shell.inspect(p) } }
        table.menuFor = { [weak self] l in guard let c = l.first else { return nil }; let m = NSMenu(); if let p = Store.shared.procs[c.pid] { m.addItem(MenuItem("Inspect \(p.name)") { self?.shell.inspect(p) }) }; m.addItem(MenuItem("Copy Address", enabled: !c.raddr.isEmpty) { Act.copy(c.raddr) }); return m }
        search.onChange = { [weak self] q in self?.query = q.lowercased(); self?.tick() }
    }
    override func find() { search.focus() }
    override func restyle() { table.restyle() }
    override func arrange(_ w: CGFloat) -> CGFloat {
        place(readout, 0, 6, w, Readout.height); var y = rest(6 + Readout.height) - 6; let g: CGFloat = 34, side = clamp(w * 0.31, 250, 360), ch = (236 + clamp((bounds.height - 772) * 0.35, -30, 120)).rounded()
        list.rows = Int((ch - Head.height) / TopList.rowHeight); place(chart, 0, y, w - side - g, ch); place(list, w - side, y, side, ch); y = rest(y + ch)
        let lh = links.height; place(head, 0, y, w - side - g, Head.height); place(links, w - side, y, side, lh)
        let th = max(300, bounds.height - y - Head.height - 24); place(table, 0, y + Head.height - 4, w - side - g, th); return y + Head.height + max(th, lh)
    }
    override var shape: CGFloat { links.height }
    private func rest(_ y: CGFloat) -> CGFloat { y + 26 }
    /// Connections that differ only in their number share a line: an app talking to one place six times over, or
    /// holding dozens of sockets open just to hear its name called.
    static func folded(_ l: [Connection]) -> [Connection] {
        var at: [String: Int] = [:], out: [Connection] = []; out.reserveCapacity(l.count)
        for c in l {
            let who = Store.shared.procs[c.pid].map { $0.group.system ? $0.id : $0.group.id } ?? -c.pid
            let k = c.raddr.isEmpty ? "\(who)/\(c.tcp)/\(c.lport >= 49152 ? 0 : c.lport)" : "\(who)/\(c.tcp)/\(c.raddr)/\(c.incoming ? -c.lport : c.rport)/\(c.state)"
            if let i = at[k] { out[i].count += 1; out[i].rx += c.rx; out[i].tx += c.tx; out[i].inRate += c.inRate; out[i].outRate += c.outRate; out[i].rtt = max(out[i].rtt, c.rtt) }
            else { var n = c; n.id = UInt64(bitPattern: Int64(k.hashValue)); at[k] = out.count; out.append(n) }
        }
        return out
    }
    /// This Mac's own addresses, by interface.
    static func own() -> [String: [String]] {
        var out: [String: [String]] = [:], list: UnsafeMutablePointer<ifaddrs>?; guard getifaddrs(&list) == 0 else { return out }; defer { freeifaddrs(list) }; var p = list
        while let i = p { p = i.pointee.ifa_next; guard let a = i.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET) else { continue }
            var h = [CChar](repeating: 0, count: 64); if getnameinfo(a, socklen_t(a.pointee.sa_len), &h, 64, nil, 0, NI_NUMERICHOST) == 0 { out[String(cString: i.pointee.ifa_name), default: []].append(String(cString: h)) } }
        return out
    }
    override func tick() {
        let s = Store.shared, h = s.host, i = Fmt.rateParts(h.netIn), o = Fmt.rateParts(h.netOut); if h.time - looked > 10 { looked = h.time; addresses = NetworkPage.own() }
        readout.figures = [(i.0, (i.1 + " in").trimmingCharacters(in: .whitespaces)), (o.0, (o.1 + " out").trimmingCharacters(in: .whitespaces))]
        let real = h.links.filter(\.outside), live = s.connections.filter { !$0.listening && !$0.local && $0.rport > 0 }
        let all = h.netIn + h.netOut; readout.line = all < 20_000 ? "Next to nothing is coming or going." : !h.netSure ? "Measuring which programs that is." : s.top(.network, 1).first.flatMap { $0.steady.net > all * 0.25 ? "\($0.name) is moving the most." : nil } ?? "No single program stands out."
        readout.dials = [.init("Received", Fmt.storage(real.reduce(0) { $0 + $1.rx }), "since start-up"), .init("Sent", Fmt.storage(real.reduce(0) { $0 + $1.tx }), "since start-up"), .init("Connections", Fmt.count(live.count), "to \(Fmt.plural(Set(live.map(\.raddr)).count, "computer"))"), .init("Slowest reply", live.map(\.rtt).max().map { $0 > 0 ? "\(Fmt.fix(Double($0), 0)) ms" : "–" } ?? "–", "there and back")]
        links.items = h.links.filter { !$0.loopback && $0.up && ($0.rx + $0.tx > 0) && addresses[$0.name] != nil }.sorted { $0.rx + $0.tx > $1.rx + $1.tx }.prefix(9).map { l in Lines.Item(title: Links.name(l.name), text: "\(l.name), \(addresses[l.name]!.joined(separator: ", "))", value: Fmt.rate(l.inRate + l.outRate)) }
        let q = query, rows = s.connections.filter { c in !c.listening && (q.isEmpty || c.raddr.contains(q) || String(c.rport) == q || String(c.lport) == q || (s.procs[c.pid]?.hay.contains(q) ?? c.process.lowercased().contains(q)) || (Hosts.shared.name(c.raddr)?.contains(q) ?? false)) }
        head.note = q.isEmpty ? "grouped by app and address" : "\(Fmt.plural(rows.count, "connection")) found"; table.show(table.sorted(NetworkPage.folded(rows))); for v in [readout, chart, list] as [NSView] { v.needsDisplay = true }
    }
}

// MARK: Ports

final class PortsPage: Page {
    private var table: DataTable<Port>!
    private let foot = FootBoard(), search = SearchBox("Port, app or folder"), open = PlateButton("Open in browser", glyph: "safari"), stop = PlateButton("Quit…")
    private lazy var which = Tabs(["Yours", "Everything"], selected: 0) { [weak self] i in self?.mine = i == 0; self?.tick() }
    private var mine = true, query = ""
    override var needs: Sampler.Needs { [.sockets] }
    override var tools: [(NSView, CGFloat)] { [(open, 142), (stop, 66), (search, 190), (which, which.fitting)] }
    override func build() {
        table = DataTable<Port>([
            Column(id: "port", title: "Port", width: 74, minWidth: 60, align: .right, cell: { Cell(String($0.port)) }, key: { .number(Double($0.port)) }, draw: { c, r, p, ink, _, _ in let f = Type.din(17); c.text(String(p.port), f, ink, x: r.maxX - 10, y: CGContext.middle(f, r.midY), .right) }, ascendingFirst: true),
            Column(id: "name", title: "Program", width: 330, minWidth: 190, align: .left, cell: { Cell($0.name + ", " + $0.detail) }, key: { .text($0.name.lowercased()) }, draw: { c, r, p, ink, dim, _ in
                let f = Type.text(12.5), y = CGContext.middle(f, r.midY); var x = r.minX + 10; if let e = p.proc { c.icon(e, in: CGRect(x: x, y: r.midY - 9, width: 18, height: 18), ink: dim) } else { Glyph.draw(c, "square.dashed", center: CGPoint(x: x + 9, y: r.midY), size: 12, dim) }; x += 27
                x += c.text(p.name, f, ink, x: x, y: y, max: r.maxX - x - 6) + 8; if r.maxX - x > 40 { c.text(p.detail, Type.text(11.5), dim, x: x, y: y, max: r.maxX - x - 8) } }, ascendingFirst: true),
            Column(id: "what", title: "Usually for", width: 140, align: .left, cell: { Cell(Service.name($0.port, tcp: $0.tcp), .dim) }, key: { .text(Service.name($0.port, tcp: $0.tcp).lowercased()) }, ascendingFirst: true),
            Column(id: "folder", title: "Running in", width: 200, align: .left, cell: { Cell(($0.folder as NSString).abbreviatingWithTildeInPath) }, key: { .text($0.folder.lowercased()) }, draw: { c, r, p, _, dim, _ in let f = Type.text(11.5); c.text(p.folder == "/" ? "" : (p.folder as NSString).abbreviatingWithTildeInPath, f, dim, x: r.minX + 10, y: CGContext.middle(f, r.midY), max: r.width - 14, middle: true) }, ascendingFirst: true),
            Column(id: "reach", title: "Who can connect", width: 170, align: .left, cell: { Cell($0.reach == .network ? "Your network" : "This Mac only") }, key: { .number($0.reach == .network ? 1 : 0) }, draw: { c, r, p, ink, dim, strong in
                let f = Type.text(12), out = p.reach == .network; Glyph.draw(c, out ? "network" : "lock", center: CGPoint(x: r.minX + 18, y: r.midY), size: 11.5, strong ? ink : out ? P.warning : dim, .medium); c.text(out ? "Your network" : "This Mac only", f, out ? ink : dim, x: r.minX + 31, y: CGContext.middle(f, r.midY), max: r.width - 34) }),
            Column(id: "kind", title: "Type", width: 54, align: .left, cell: { Cell($0.tcp ? "TCP" : "UDP", .dim) }, key: { .text($0.tcp ? "TCP" : "UDP") }),
            Column(id: "pid", title: "ID", width: 62, cell: { Cell(String($0.pid), .dim) }, key: { .number(Double($0.pid)) }),
        ], sort: "port", ascending: true) { $0.id }
        table.rowHeight = 32; table.droppable = ["what", "kind", "pid", "folder"]; table.emptyText = "Nothing is listening"; table.gutter = 12
        table.onSort = { [weak self] in self?.tick() }; table.onOpen = { [weak self] p in self?.browse(p) }; table.onSelect = { [weak self] _ in self?.sync() }
        table.onDelete = { [weak self] l in Act.quit(l.compactMap(\.proc), from: self?.window) }
        table.menuFor = { [weak self] l in
            guard let p = l.first, let s = self else { return nil }; let m = NSMenu(); m.autoenablesItems = false
            m.addItem(MenuItem("Open in Browser", enabled: p.tcp) { s.browse(p) }); m.addItem(MenuItem("Copy Address") { Act.copy(p.tcp ? "http://localhost:\(p.port)" : "localhost:\(p.port)") })
            if let ip = NetworkPage.own()["en0"]?.first, p.reach == .network { m.addItem(MenuItem("Copy Address for Other Devices") { Act.copy("http://\(ip):\(p.port)") }) }
            if !p.folder.isEmpty && p.folder != "/" { m.addItem(MenuItem("Open Its Folder") { NSWorkspace.shared.open(URL(fileURLWithPath: p.folder)) }) }
            m.addItem(.separator()); if let q = p.proc { m.addItem(MenuItem("Inspect") { s.shell.inspect(q) }); m.addItem(MenuItem("Quit \(q.name)…", enabled: Act.canQuit(q)) { Act.quit([q], from: s.window) }) }; return m
        }
        open.onPress = { [weak self] in if let p = self?.table.selection.first { self?.browse(p) } }; stop.onPress = { [weak self] in guard let s = self else { return }; Act.quit(s.table.selection.compactMap(\.proc), from: s.window) }
        search.onChange = { [weak self] q in self?.query = q.lowercased(); self?.tick() }
        foot.text = { [weak self] in let r = self?.table.rows ?? []; return ("\(Fmt.plural(r.count, "port")) open, \(r.filter { $0.reach == .network }.count) of them to other computers on your network", "Return opens one in your browser") }
        add(table, foot); sync()
    }
    private func sync() { let l = table.selection; open.enabled = l.count == 1 && l[0].tcp; stop.enabled = l.contains { $0.proc.map(Act.canQuit) ?? false } }
    private func browse(_ p: Port) { if p.tcp, let u = URL(string: "http://localhost:\(p.port)") { NSWorkspace.shared.open(u) } }
    override func layout() { super.layout(); let m = ScrollPage.margin; table.frame = CGRect(x: m, y: 2, width: bounds.width - m - 14, height: bounds.height - 32); foot.frame = CGRect(x: m, y: bounds.height - 30, width: bounds.width - m * 2, height: 30) }
    override func restyle() { table?.restyle() }
    override func find() { search.focus() }
    override var chosen: [Entity] { table.selection.compactMap(\.proc) }
    override func opened() { window?.makeFirstResponder(table.table) }
    override func tick() {
        let q = query, r = Port.open(Store.shared.connections).filter { p in (!mine || !p.system) && (q.isEmpty || String(p.port).hasPrefix(q) || p.name.lowercased().contains(q) || p.detail.lowercased().contains(q) || p.folder.lowercased().contains(q)) }
        table.show(table.sorted(r)); foot.needsDisplay = true; sync()
    }
}
