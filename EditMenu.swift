import AppKit

@MainActor func installEditMenu(name:String){
    let main=NSMenu()
    let app=NSMenu(title:name),edit=NSMenu(title:"编辑")
    app.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
    app.addItem(withTitle:"退出"+name,action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
    edit.addItem(withTitle:"剪切",action:#selector(NSText.cut(_:)),keyEquivalent:"x")
    edit.addItem(withTitle:"复制",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
    edit.addItem(withTitle:"粘贴",action:#selector(NSText.paste(_:)),keyEquivalent:"v")
    edit.addItem(withTitle:"全选",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
    for group in [app,edit] {
        let entry=NSMenuItem()
        main.addItem(entry)
        entry.submenu=group
    }
    NSApp.mainMenu=main
}
