// Barra lateral para Napkin Canvas. En la raíz (~/Napkin si no se elige otra), una carpeta con diseños .html es un
// canvas suelto; cualquier otra es una sección y cada subcarpeta suya un canvas. Los nombres visibles se guardan en .nombres.json: renombrar no mueve archivos.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

let raiz: URL = {
    // Otra carpeta: defaults write local.napkin.disenos carpeta /ruta/completa
    if let c = UserDefaults.standard.string(forKey: "carpeta"), !c.isEmpty {
        return URL(fileURLWithPath: (c as NSString).expandingTildeInPath)
    }
    return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Napkin")
}()
let napkinApp = URL(fileURLWithPath: "/Applications/Napkin Canvas.app")
let napkinBin = napkinApp.appendingPathComponent("Contents/MacOS/napkin")
let ancho: CGFloat = 220
let violeta = Color(red: 0.353, green: 0.353, blue: 0.949)

struct Canvas: Identifiable { let id: String; let url: URL; var nombre: String }
struct Seccion: Identifiable {
    let id: String; var nombre: String; var canvases: [Canvas]
    /// El grupo de los canvas sueltos no es una carpeta: no se renombra, no se borra ni se crea nada en él.
    var esSueltos: Bool { id.isEmpty }
}
struct Diseno: Identifiable { let id: URL; let titulo: String }

final class Modelo: ObservableObject {
    @Published var secciones: [Seccion] = []
    @Published var activo = ""
    @Published var editando: String?
    @Published var borrador = ""
    @Published var plegada = false
    @Published var aviso: String?
    @Published var exportando = false
    @Published var cerradas = Set(UserDefaults.standard.stringArray(forKey: "cerradas") ?? []) {
        didSet { UserDefaults.standard.set(Array(cerradas), forKey: "cerradas") }
    }
    private var reciente: String?
    private var nombresRotos = false
    private(set) var pendiente: String?   // borrado que espera a que se cierre su pestaña
    private var nombres: [String: String] = [:]
    private let archivo = raiz.appendingPathComponent(".nombres.json")

    func carpetas(_ u: URL) -> [URL] {
        let c = (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return c.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
    func recargar() {
        if editando != nil { return }
        if let d = try? Data(contentsOf: archivo) {
            if let n = try? JSONDecoder().decode([String: String].self, from: d) { nombres = n; nombresRotos = false }
            else if !nombresRotos { nombresRotos = true; aviso = "El archivo .nombres.json tiene un error. No se guardan nombres hasta corregirlo." }
        }
        let todas = carpetas(raiz), sueltos = todas.filter(esCanvas)
        secciones = todas.filter { !sueltos.contains($0) }.map { s in
            let ids = s.lastPathComponent
            return Seccion(id: ids, nombre: nombres[ids] ?? ids, canvases: carpetas(s).map { c in
                let id = ids + "/" + c.lastPathComponent
                return Canvas(id: id, url: c, nombre: nombres[id] ?? c.lastPathComponent)
            })
        }
        if !sueltos.isEmpty {
            secciones.append(Seccion(id: "", nombre: "Sin sección", canvases: sueltos.map { c in
                let id = c.lastPathComponent
                return Canvas(id: id, url: c, nombre: nombres[id] ?? id)
            }))
        }
    }
    /// Una carpeta de la raíz con diseños adentro es un canvas; sus subcarpetas son recursos (img, fonts), no canvas.
    func esCanvas(_ u: URL) -> Bool { !archivosDiseno(u).isEmpty }
    /// El nombre, o el nombre con un número si otra carpeta del mismo lugar ya se ve así.
    func libre(_ t: String, para id: String) -> String {
        let propia = raiz.appendingPathComponent(id), padre = (id as NSString).deletingLastPathComponent
        let usados = carpetas(propia.deletingLastPathComponent()).map(\.lastPathComponent)
            .filter { $0 != propia.lastPathComponent }
            .map { nombres[padre.isEmpty ? $0 : padre + "/" + $0] ?? $0 }
        var n = t, i = 2
        while usados.contains(where: { $0.localizedCaseInsensitiveCompare(n) == .orderedSame }) { n = "\(t) \(i)"; i += 1 }
        return n
    }
    func empezar(_ id: String, _ nombre: String) {
        var id = id
        if editando != nil && editando != id { id = vigente(id, guardar()) }
        borrador = nombre; editando = id
    }
    func cancelar() { editando = nil; reciente = nil; recargar() }
    /// Si al guardar se movió una carpeta, el id que tenía la vista quedó viejo.
    func vigente(_ id: String, _ mov: (de: String, a: String)?) -> String {
        guard let mov else { return id }
        return id == mov.de ? mov.a : id.hasPrefix(mov.de + "/") ? mov.a + id.dropFirst(mov.de.count) : id
    }
    func alternar(_ id: String) { if cerradas.remove(id) == nil { cerradas.insert(id) } }
    func escribirNombres() {
        if nombresRotos { return }
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do { try e.encode(nombres).write(to: archivo, options: .atomic) } catch { aviso = "No se pudo guardar el nombre" }
    }
    @discardableResult func guardar() -> (de: String, a: String)? {
        guard let id = editando else { return nil }
        editando = nil
        let nueva = reciente == id; reciente = nil
        var mov: (de: String, a: String)?
        let escrito = borrador.trimmingCharacters(in: .whitespacesAndNewlines)
        let t = escrito.isEmpty ? "" : libre(escrito, para: id)
        let viejo = raiz.appendingPathComponent(id)
        if !t.isEmpty {
            // Solo si es nueva y sigue vacía (sin abrir) la carpeta toma el nombre; así la pestaña de Napkin también.
            let vacia = (try? FileManager.default.contentsOfDirectory(atPath: viejo.path))?.isEmpty == true
            let sirve = !t.hasPrefix(".") && !t.contains("/") && !t.contains(":")
            let destino = viejo.deletingLastPathComponent().appendingPathComponent(sirve ? t : "x")
            if t == viejo.lastPathComponent { nombres[id] = nil }
            else if nueva && vacia && sirve && !FileManager.default.fileExists(atPath: destino.path),
                    (try? FileManager.default.moveItem(at: viejo, to: destino)) != nil {
                let padre = (id as NSString).deletingLastPathComponent
                let nuevo = padre.isEmpty ? t : padre + "/" + t
                nombres = nombres.filter { k, _ in ![id, nuevo].contains { k == $0 || k.hasPrefix($0 + "/") } }
                mov = (id, nuevo)
            } else { nombres[id] = t }
            escribirNombres()
        }
        recargar()
        return mov
    }
    func nueva(en seccion: String?) {
        let sec = seccion.map { vigente($0, guardar()) }
        if sec == nil { guardar() }
        if let sec { cerradas.remove(sec) }
        let padre = sec.map { raiz.appendingPathComponent($0) } ?? raiz
        let base = sec == nil ? "Nueva sección" : "Nuevo canvas"
        var n = base, i = 2
        while FileManager.default.fileExists(atPath: padre.appendingPathComponent(n).path) { n = "\(base) \(i)"; i += 1 }
        do { try FileManager.default.createDirectory(at: padre.appendingPathComponent(n), withIntermediateDirectories: false) }
        catch { aviso = "No se pudo crear la carpeta"; return }
        let id = sec.map { $0 + "/" + n } ?? n
        nombres = nombres.filter { $0.key != id && !$0.key.hasPrefix(id + "/") }; escribirNombres()
        recargar(); empezar(id, n); reciente = id
    }
    func archivosDiseno(_ u: URL) -> [URL] {
        let c = (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return c.filter { ["html", "htm"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
    func disenos(_ u: URL) -> [Diseno] {
        archivosDiseno(u).map { f in
            var t = f.deletingPathExtension().lastPathComponent
            if let h = try? String(contentsOf: f, encoding: .utf8), let x = h.range(of: "<title>", options: .caseInsensitive),
               let y = h.range(of: "</title>", options: .caseInsensitive, range: x.upperBound..<h.endIndex) {
                let v = h[x.upperBound..<y.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "&amp;", with: "&")
                if !v.isEmpty { t = v }
            }
            return Diseno(id: f, titulo: t)
        }
    }
    var canvasActivo: Canvas? { secciones.flatMap(\.canvases).first { $0.url.path == activo } }

    // Borrar: siempre a la Papelera, nunca definitivo.
    /// Se mira el disco al preguntar, y solo se dice que algo está vacío si no tiene ningún archivo a la vista.
    func textoBorrado(id: String, nombre: String) -> (titulo: String, detalle: String) {
        let u = raiz.appendingPathComponent(id), d = archivosDiseno(u).count, recuperar = "a la Papelera y lo puedes recuperar desde ahí."
        let visibles = try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        let vacia = visibles?.isEmpty == true
        if id.contains("/") || d > 0 {
            return ("¿Borrar el canvas «\(nombre)»?", vacia ? "Está vacío. Va a la Papelera."
                : d == 0 ? "No tiene diseños, pero sí otros archivos. Va \(recuperar)" : "Tiene \(d) \(d == 1 ? "diseño" : "diseños"). Va \(recuperar)")
        }
        let n = carpetas(u).count
        return ("¿Borrar la sección «\(nombre)»?", vacia ? "Está vacía. Va a la Papelera."
            : n == 0 ? "No tiene canvas, pero sí otros archivos. Todo va \(recuperar)" : "Tiene \(n) canvas, que se borran con ella. Todo va \(recuperar)")
    }
    func confirmarBorrado(id: String, nombre: String) {
        let id = vigente(id, guardar())
        let a = NSAlert(); a.alertStyle = .warning
        (a.messageText, a.informativeText) = textoBorrado(id: id, nombre: nombre)
        a.addButton(withTitle: "Borrar").hasDestructiveAction = true
        a.addButton(withTitle: "Cancelar").keyEquivalent = "\u{1b}"
        a.window.level = .modalPanel
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        // Con la pestaña abierta, Napkin volvería a crear la carpeta al guardar: se espera a que se cierre.
        consultarAbiertos { rutas in
            guard let rutas else { self.aviso = "Napkin no responde. Prueba borrar de nuevo."; return }
            if self.abierto(id, rutas) { self.pendiente = id; self.aviso = "Cierra la pestaña de «\(nombre)» en Napkin (⌘W) y se borra sola." }
            else { self.borrar(id) }
        }
    }
    func abierto(_ id: String, _ rutas: [String]) -> Bool {
        let u = raiz.appendingPathComponent(id).path
        return rutas.contains { $0 == u || $0.hasPrefix(u + "/") }
    }
    func cerrarAviso() { aviso = nil; pendiente = nil }
    func revisarPendiente(_ rutas: [String]) {
        guard let id = pendiente, editando == nil, !abierto(id, rutas) else { return }
        pendiente = nil; aviso = nil; borrar(id)
    }
    func borrar(_ id: String) {
        let u = raiz.appendingPathComponent(id)
        guard !id.isEmpty, secciones.contains(where: { $0.id == id || $0.canvases.contains { $0.id == id } }) else { return }
        do { try FileManager.default.trashItem(at: u, resultingItemURL: nil) }
        catch { aviso = "No se pudo borrar"; return }
        nombres = nombres.filter { $0.key != id && !$0.key.hasPrefix(id + "/") }
        escribirNombres(); cerradas.remove(id); recargar()
    }

    // Compartir
    func elegirPDF(_ archivos: [URL], nombre: String) {
        let p = NSSavePanel(); p.allowedContentTypes = [.pdf]; p.level = .modalPanel
        p.nameFieldStringValue = nombre.replacingOccurrences(of: "/", with: "-") + ".pdf"
        p.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let d = p.url else { return }
        exportar(archivos, a: d) { ok in if ok { NSWorkspace.shared.activateFileViewerSelecting([d]) } }
    }
    func exportar(_ archivos: [URL], a destino: URL, fin: @escaping (Bool) -> Void) {
        exportando = true; aviso = nil
        let p = Process(); p.executableURL = napkinBin
        p.arguments = ["pdf"] + archivos.map(\.path) + ["-o", destino.path, "--compression", "share"]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        p.terminationHandler = { q in DispatchQueue.main.async {
            self.exportando = false; let ok = q.terminationStatus == 0
            if !ok { self.aviso = "No se pudo exportar el PDF" }
            fin(ok)
        } }
        do { try p.run() } catch { exportando = false; aviso = "No se encontró Napkin Canvas"; fin(false) }
    }
    func verEnNavegador(_ f: URL) {
        // El navegador predeterminado, aunque los .html estén asociados a un editor.
        guard let nav = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!) else { aviso = "No hay navegador"; return }
        NSWorkspace.shared.open([f], withApplicationAt: nav, configuration: NSWorkspace.OpenConfiguration())
    }
    func abrir(_ c: Canvas) {
        let conf = NSWorkspace.OpenConfiguration()
        conf.environment = ["NAPKIN_NO_UPDATE_CHECK": "1"]
        NSWorkspace.shared.open([c.url], withApplicationAt: napkinApp, configuration: conf) { _, e in
            DispatchQueue.main.async { self.aviso = e == nil ? nil : "No se pudo abrir el canvas" }
        }
    }
    /// Los tableros abiertos; vacío si Napkin está cerrado, nil si no contestó.
    private func tableros(_ fin: @escaping ([[String: Any]]?) -> Void) {
        var r = URLRequest(url: URL(string: "http://127.0.0.1:4318/api/boards.list")!)
        r.httpMethod = "POST"; r.timeoutInterval = 1; r.httpBody = Data("{}".utf8)
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        URLSession.shared.dataTask(with: r) { d, _, e in
            let j = d.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let cerrado = (e as? URLError)?.code == .cannotConnectToHost
            DispatchQueue.main.async { fin(j?["boards"] as? [[String: Any]] ?? (cerrado ? [] : nil)) }
        }.resume()
    }
    func consultarAbiertos(_ fin: @escaping ([String]?) -> Void) { tableros { fin($0?.compactMap { $0["folder"] as? String }) } }
    func consultarActivo() {
        tableros { b in
            guard let b else { return }
            let f = b.first { $0["inFront"] as? Bool == true }?["folder"] as? String ?? ""
            if self.activo != f { self.activo = f }
            self.revisarPendiente(b.compactMap { $0["folder"] as? String })
        }
    }
}

struct Nombre: View {
    @ObservedObject var m: Modelo
    let id: String, nombre: String
    @FocusState private var foco: Bool
    var body: some View {
        if m.editando == id {
            TextField("Nombre", text: $m.borrador).textFieldStyle(.plain).focused($foco)
                .onSubmit { m.guardar() }.onExitCommand { m.cancelar() }
                .onAppear { NSApp.activate(ignoringOtherApps: true); DispatchQueue.main.async { foco = true } }
                .onChange(of: foco) { _, f in if !f && m.editando == id { m.guardar() } }
        } else { Text(nombre).lineLimit(1).truncationMode(.tail) }
    }
}

struct Boton: View {
    let icono: String, ayuda: String; let accion: () -> Void
    var body: some View {
        Button(action: accion) { Image(systemName: icono).font(.system(size: 12, weight: .medium)).frame(width: 24, height: 24).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(.secondary).help(ayuda).accessibilityLabel(ayuda)
    }
}

struct Opciones<C: View>: View {
    let ayuda: String; @ViewBuilder let items: () -> C
    var body: some View {
        Menu { items() } label: { Image(systemName: "ellipsis").font(.system(size: 12, weight: .medium)) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 24, height: 24)
            .foregroundStyle(.secondary).help(ayuda).accessibilityLabel(ayuda)
    }
}

struct FilaSeccion: View {
    @ObservedObject var m: Modelo; let s: Seccion
    var cerrada: Bool { m.cerradas.contains(s.id) }
    @ViewBuilder var acciones: some View {
        Button("Nuevo canvas") { m.nueva(en: s.id) }
        Button("Cambiar nombre") { m.empezar(s.id, s.nombre) }
        Divider()
        Button("Borrar sección…", role: .destructive) { m.confirmarBorrado(id: s.id, nombre: s.nombre) }
    }
    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).rotationEffect(.degrees(cerrada ? 0 : 90)).frame(width: 16)
                Nombre(m: m, id: s.id, nombre: s.nombre).font(.system(size: 12, weight: .semibold))
                if cerrada && !s.canvases.isEmpty { Text("\(s.canvases.count)").font(.system(size: 12)).opacity(0.7) }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary).frame(height: 28).contentShape(Rectangle())
            .onTapGesture { if m.editando != s.id { m.guardar(); withAnimation(.easeOut(duration: 0.15)) { m.alternar(s.id) } } }
            .accessibilityAddTraits(.isButton).accessibilityLabel("\(cerrada ? "Expandir" : "Contraer") \(s.nombre)")
            if !s.esSueltos {
                Opciones(ayuda: "Opciones de \(s.nombre)") { acciones }
                Boton(icono: "plus", ayuda: "Nuevo canvas en \(s.nombre)") { m.nueva(en: s.id) }
            }
        }.padding(.top, 8).contextMenu { if !s.esSueltos { acciones } }
    }
}

struct FilaCanvas: View {
    @ObservedObject var m: Modelo; let c: Canvas
    var activo: Bool { m.activo == c.url.path }
    @ViewBuilder var acciones: some View {
        Button("Abrir") { if m.editando == c.id { m.cancelar() } else { m.guardar() }; m.abrir(c) }
        Button("Cambiar nombre") { m.empezar(c.id, c.nombre) }
        Button("Mostrar en Finder") { NSWorkspace.shared.activateFileViewerSelecting([c.url]) }
        Divider()
        Button("Borrar canvas…", role: .destructive) { m.confirmarBorrado(id: c.id, nombre: c.nombre) }
    }
    var body: some View {
        HStack(spacing: 0) {
            HStack { Nombre(m: m, id: c.id, nombre: c.nombre); Spacer(minLength: 0) }
                .font(.system(size: 13)).padding(.leading, 20).frame(height: 28).contentShape(Rectangle())
                .onTapGesture { if m.editando != c.id { m.guardar(); m.abrir(c) } }
                .accessibilityAddTraits(.isButton)
            Opciones(ayuda: "Opciones de \(c.nombre)") { acciones }
        }
        .background(RoundedRectangle(cornerRadius: 6).fill(activo ? violeta : .clear))
        .contextMenu { acciones }
    }
}

struct Compartir: View {
    @ObservedObject var m: Modelo
    func etiqueta(_ t: String, _ i: String) -> some View {
        Label(t, systemImage: i).font(.system(size: 13, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).frame(height: 32).background(RoundedRectangle(cornerRadius: 7).fill(Color(white: 0.2))).contentShape(Rectangle())
    }
    var body: some View {
        let c = m.canvasActivo, l = c.map { m.disenos($0.url) } ?? []
        VStack(alignment: .leading, spacing: 6) {
            Text(c == nil ? "Abre un canvas para compartirlo" : l.isEmpty ? "«\(c!.nombre)» está vacío" : c!.nombre)
                .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).padding(.leading, 2)
            Group {
                if let c, l.count > 1 {
                    Menu {
                        Button("Todo el canvas (\(l.count) páginas)") { m.elegirPDF(l.map(\.id), nombre: c.nombre) }
                        Divider()
                        ForEach(l) { d in Button(d.titulo) { m.elegirPDF([d.id], nombre: d.titulo) } }
                    } label: { etiqueta(m.exportando ? "Exportando…" : "Exportar PDF", "square.and.arrow.up") }
                    Menu { ForEach(l) { d in Button(d.titulo) { m.verEnNavegador(d.id) } } } label: { etiqueta("Ver en el navegador", "safari") }
                } else {
                    Button { if let d = l.first { m.elegirPDF([d.id], nombre: d.titulo) } } label: { etiqueta(m.exportando ? "Exportando…" : "Exportar PDF", "square.and.arrow.up") }
                    Button { if let d = l.first { m.verEnNavegador(d.id) } } label: { etiqueta("Ver en el navegador", "safari") }
                }
            }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).disabled(l.isEmpty || m.exportando).opacity(l.isEmpty ? 0.45 : 1)
        }.padding(10)
    }
}

struct Barra: View {
    @ObservedObject var m: Modelo
    var body: some View {
        if m.plegada {
            Boton(icono: "sidebar.left", ayuda: "Mostrar los diseños") { m.plegada = false }
                .frame(width: 32, height: 32).background(Color(white: 0.13)).clipShape(RoundedRectangle(cornerRadius: 8))
                .environment(\.colorScheme, .dark)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    Text("Diseños").font(.system(size: 14, weight: .semibold)); Spacer()
                    Boton(icono: "sidebar.left", ayuda: "Ocultar la barra") { m.guardar(); m.plegada = true }
                }.padding(.leading, 14).padding(.trailing, 8).frame(height: 44)
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(m.secciones) { s in
                            FilaSeccion(m: m, s: s)
                            if !m.cerradas.contains(s.id) {
                                ForEach(s.canvases) { FilaCanvas(m: m, c: $0) }
                                if s.canvases.isEmpty { Text("Sin canvas todavía").font(.system(size: 12)).foregroundStyle(.secondary).padding(.leading, 20).frame(height: 24) }
                            }
                        }
                        Button { m.nueva(en: nil) } label: {
                            Label("Nueva sección", systemImage: "plus").font(.system(size: 13, weight: .medium)).frame(maxWidth: .infinity).frame(height: 32)
                                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color(white: 0.34))).contentShape(Rectangle())
                        }.buttonStyle(.plain).padding(.top, 14)
                    }.padding(.horizontal, 8).padding(.bottom, 12)
                }
                if let a = m.aviso {
                    HStack(alignment: .top, spacing: 4) {
                        Text(a).font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading)
                        Boton(icono: "xmark", ayuda: "Cerrar el aviso") { m.cerrarAviso() }
                    }.padding(.leading, 12).padding(.vertical, 6).background(Color(white: 0.2))
                }
                Divider()
                Compartir(m: m)
            }
            .frame(width: ancho).frame(maxHeight: .infinity).background(Color(white: 0.11)).environment(\.colorScheme, .dark)
        }
    }
}

final class Panel: NSPanel { override var canBecomeKey: Bool { true } }

final class Delegado: NSObject, NSApplicationDelegate {
    let m = Modelo(); var panel: Panel!; var vista = false; var pasos = 0
    func applicationDidFinishLaunching(_ n: Notification) {
        panel = Panel(contentRect: .init(x: 0, y: 0, width: ancho, height: 600), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.level = .floating; panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        panel.contentView = NSHostingView(rootView: Barra(m: m))
        try? FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
        m.recargar()
        if napkin() == nil {
            let conf = NSWorkspace.OpenConfiguration(); conf.environment = ["NAPKIN_NO_UPDATE_CHECK": "1"]
            NSWorkspace.shared.openApplication(at: napkinApp, configuration: conf) { _, e in
                if let e { NSLog("No se pudo abrir Napkin: %@", e.localizedDescription) }
            }
        }
        let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.seguir() }
        RunLoop.main.add(t, forMode: .common)
    }
    func napkin() -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { $0.executableURL?.lastPathComponent == "napkin" && $0.activationPolicy == .regular }
    }
    func seguir() {
        pasos += 1
        guard let app = napkin() else { panel.orderOut(nil); if vista { NSApp.terminate(nil) }; return }
        vista = true
        let frente = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard frente == app.processIdentifier || frente == getpid(), let v = ventana(app.processIdentifier) else { panel.orderOut(nil); return }
        if pasos % 5 == 0 { m.consultarActivo() }
        if pasos % 15 == 0 { m.recargar() }
        let alto = NSScreen.screens.first?.frame.height ?? 0
        let pantalla = NSScreen.screens.first { $0.frame.contains(NSPoint(x: v.midX, y: alto - v.midY)) }?.frame ?? .zero
        // Al lado de la ventana si hay lugar; si no, sobre su borde izquierdo, debajo de las pestañas.
        let fuera = v.minX - pantalla.minX >= ancho
        let f: NSRect
        if m.plegada { f = NSRect(x: v.minX + 8, y: alto - v.minY - 48 - 32, width: 32, height: 32) }
        else if fuera { f = NSRect(x: v.minX - ancho, y: alto - v.maxY, width: ancho, height: v.height) }
        else { f = NSRect(x: v.minX, y: alto - v.maxY, width: ancho, height: v.height - 40) }
        if panel.frame != f { panel.setFrame(f, display: true) }
        if !panel.isVisible { panel.orderFront(nil) }
    }
    func ventana(_ pid: pid_t) -> CGRect? {
        let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return l.filter { $0[kCGWindowOwnerPID as String] as? pid_t == pid && $0[kCGWindowLayer as String] as? Int == 0 }
            .compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
            .first { $0.width > 400 && $0.height > 300 }
    }
}

let app = NSApplication.shared
let delegado = Delegado()
app.delegate = delegado
app.setActivationPolicy(.accessory)
app.run()
