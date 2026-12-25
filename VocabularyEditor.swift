import AppKit

@MainActor protocol VocabularyOwner: AnyObject {
    var vocabulary: Vocabulary { get }
    func applyVocabulary(_ next: Vocabulary) throws
    func vocabularyEditorDidClose()
}

/// Edits a single draft at a time. Filtering the list never changes the draft.
@MainActor final class VocabularyEditor: NSObject, NSWindowDelegate, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private unowned let owner: any VocabularyOwner
    private let demo: Bool
    private let window = NSWindow(contentRect:NSRect(x:0,y:0,width:814,height:580),
                                  styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
    private let search = NSSearchField()
    private let filter = NSPopUpButton()
    private let table = NSTableView()
    private let count = NSTextField(labelWithString:"")
    private let empty = NSTextField(wrappingLabelWithString:"")
    private let heading = NSTextField(labelWithString:"")
    private let enabled = NSButton(checkboxWithTitle:"启用此词条",target:nil,action:nil)
    private let kinds = NSSegmentedControl(labels:VocabularyKind.allCases.map{$0.title},
                                          trackingMode:.selectOne,target:nil,action:nil)
    private let guide = NSTextField(wrappingLabelWithString:"")
    private let fromLabel = NSTextField(labelWithString:""), toLabel = NSTextField(labelWithString:"")
    private let from = NSTextField(), to = NSTextField()
    private let message = NSTextField(wrappingLabelWithString:"")
    private let save = NSButton(), remove = NSButton()
    private let sample = NSTextField()
    private let result = NSTextView()
    private var filtered:[VocabularyEntry]=[]
    private var original:VocabularyEntry?
    private var updating = false
    private var kind:VocabularyKind { VocabularyKind.allCases[kinds.selectedSegment] }
    var visible:Bool { window.isVisible }

    init(owner:any VocabularyOwner, demo:Bool=false) {
        self.owner=owner
        self.demo=demo
        super.init()
        window.title=demo ? "词库试用 · 关闭后重置" : "口述中译英 · 自定义词库"
        window.isReleasedWhenClosed=false
        window.isRestorable=false
        window.delegate=self
        let view=window.contentView!
        func put(_ v:NSView,_ x:CGFloat,_ top:CGFloat,_ w:CGFloat,_ h:CGFloat) {
            v.frame=NSRect(x:x,y:view.bounds.height-top-h,width:w,height:h)
            view.addSubview(v)
        }
        func line(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat) {
            let rule=NSBox()
            rule.boxType = .separator
            put(rule,x,y,w,h)
        }
        func button(_ b:NSButton,_ text:String,_ action:Selector,_ x:CGFloat,_ y:CGFloat,_ width:CGFloat) {
            b.title=text
            b.bezelStyle = .rounded
            b.controlSize = .large
            b.target=self
            b.action=action
            put(b,x,y,width,38)
        }
        func field(_ f:NSTextField,_ y:CGFloat) {
            f.delegate=self
            f.font = .systemFont(ofSize:14)
            f.usesSingleLineMode=true
            f.lineBreakMode = .byClipping
            f.cell?.isScrollable=true
            f.isAutomaticTextCompletionEnabled=false
            put(f,323,y,465,29)
        }
        let listTitle=NSTextField(labelWithString:demo ? "示例词库" : "我的词库")
        listTitle.font = .systemFont(ofSize:19,weight:.semibold)
        put(listTitle,21,21,147,29)
        let add=NSButton()
        button(add,"新增词条",#selector(addEntry),165,14,116)
        add.image=NSImage(systemSymbolName:"plus",accessibilityDescription:nil)
        add.imagePosition = .imageLeading
        search.placeholderString="搜索词条或内容"
        search.sendsSearchStringImmediately=true
        search.target=self
        search.action=#selector(refreshList)
        put(search,20,63,257,27)
        filter.addItems(withTitles:["全部类型"]+VocabularyKind.allCases.map{$0.title})
        filter.target=self
        filter.action=#selector(refreshList)
        filter.setAccessibilityLabel("按类型筛选")
        put(filter,17,101,135,28)
        count.alignment = .right
        count.textColor = .secondaryLabelColor
        put(count,154,106,123,22)

        let column=NSTableColumn(identifier:NSUserInterfaceItemIdentifier("entry"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView=nil
        table.style = .plain
        table.rowHeight=54
        table.intercellSpacing=NSSize(width:0,height:1)
        table.allowsMultipleSelection=false
        table.allowsEmptySelection=true
        table.setAccessibilityLabel("已保存的词条")
        table.backgroundColor = .clear
        table.dataSource=self
        table.delegate=self
        let list=NSScrollView()
        list.drawsBackground=false
        list.hasVerticalScroller=true
        list.autohidesScrollers=true
        put(list,15,141,267,353)
        list.documentView=table
        column.width=list.contentSize.width
        empty.font = .systemFont(ofSize:14)
        empty.textColor = .secondaryLabelColor
        empty.alignment = .center
        put(empty,26,250,245,90)
        line(296,0,1,510)

        heading.font = .systemFont(ofSize:19,weight:.semibold)
        put(heading,323,21,290,29)
        enabled.target=self
        enabled.action=#selector(changed)
        put(enabled,688,23,102,25)
        kinds.segmentDistribution = .fillEqually
        kinds.controlSize = .large
        kinds.target=self
        kinds.action=#selector(changed)
        kinds.setAccessibilityLabel("词条类型")
        kinds.selectedSegment=0
        put(kinds,320,60,471,35)
        guide.textColor = .secondaryLabelColor
        put(guide,323,104,465,36)
        for (label,y) in [(fromLabel,144),(toLabel,214)] {
            label.font = .systemFont(ofSize:13,weight:.medium)
            put(label,323,CGFloat(y),465,22)
        }
        field(from,168)
        field(to,238)
        message.font = .systemFont(ofSize:12,weight:.medium)
        put(message,323,276,465,34)
        button(remove,"删除词条…",#selector(deleteEntry),318,305,106)
        button(save,"保存词条",#selector(saveEntry),674,305,119)
        save.bezelColor = .controlAccentColor
        save.keyEquivalent="s"
        save.keyEquivalentModifierMask = .command
        line(323,356,465,1)

        let trial=NSTextField(labelWithString:"本机试一试")
        trial.font = .systemFont(ofSize:16,weight:.semibold)
        put(trial,323,371,135,24)
        let hint=NSTextField(labelWithString:"仅预览已保存的词条替换，不翻译整句")
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize:12)
        hint.alignment = .right
        put(hint,453,374,335,21)
        field(sample,405)
        sample.placeholderString="输入一句话，看看哪些词会生效"
        sample.setAccessibilityLabel("本机词库匹配测试")
        let output=NSScrollView()
        output.drawsBackground=false
        output.hasVerticalScroller=true
        output.autohidesScrollers=true
        put(output,323,444,465,52)
        result.isEditable=false
        result.isSelectable=true
        result.drawsBackground=false
        result.isRichText=false
        result.font = .systemFont(ofSize:14)
        result.textContainerInset = .zero
        result.textContainer?.lineFragmentPadding=0
        result.textContainer?.widthTracksTextView=true
        result.autoresizingMask = [.width]
        result.isVerticallyResizable=true
        result.isHorizontallyResizable=false
        result.frame=NSRect(origin:.zero,size:output.contentSize)
        result.setAccessibilityLabel("本机匹配结果")
        output.documentView=result
        line(0,510,814,1)
        let privacy=NSTextField(wrappingLabelWithString:"词库仅保存在这台 Mac 上。AI 翻译会将纠正后的句子发给所选服务。\n快捷短语整句匹配后直接填入英文，不请求翻译，也不会自动发送消息。")
        if demo {
            privacy.stringValue="输入「我用快考同准备考试」可试纠错和固定译名，输入「会议确认」可试快捷短语。\n这里只预览词条替换。修改仅在当前窗口有效，关闭后重置，不影响正在使用的版本。"
        }
        privacy.font = .systemFont(ofSize:12)
        privacy.textColor = .secondaryLabelColor
        put(privacy,22,526,630,44)
        button(NSButton(),"完成",#selector(done),689,526,105)
        window.center()
    }

    func show() {
        if !visible {
            search.stringValue=""
            filter.selectItem(at:0)
            load(owner.vocabulary.entries.first)
            refreshList()
            if demo { sample.stringValue="我用快考同准备考试" }
            preview()
            window.initialFirstResponder=demo ? sample : (original == nil ? from : search)
        }
        if NSApp.activationPolicy() != .regular {NSApp.setActivationPolicy(.regular)}
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }

    private var modified:Bool {
        guard let original else {return !from.stringValue.isEmpty || !to.stringValue.isEmpty}
        return kind != original.kind || from.stringValue != original.source ||
            to.stringValue != original.target || (enabled.state == .on) != original.enabled
    }

    private func load(_ entry:VocabularyEntry?) {
        original=entry
        heading.stringValue=entry == nil ? "新建词条" : "编辑词条"
        remove.isHidden=entry == nil
        kinds.selectedSegment=entry.map { VocabularyKind.allCases.firstIndex(of:$0.kind)! }
            ?? max(0,filter.indexOfSelectedItem-1)
        enabled.state=entry?.enabled == false ? .off : .on
        from.stringValue=entry?.source ?? ""
        to.stringValue=entry?.target ?? ""
        changed()
    }

    @objc private func changed() {
        let sourceTitle,targetTitle,sourceExample,targetExample,help:String
        switch kind {
        case .term:
            (sourceTitle,targetTitle,sourceExample,targetExample,help)=("口述词","固定英文写法","快考通","Quick Pass Exam","让品牌名、人名或术语在译文中保持指定的英文写法。")
        case .correction:
            (sourceTitle,targetTitle,sourceExample,targetExample,help)=("经常识别成","纠正为","快考同","快考通","先纠正常见误听，再按正确写法匹配固定译名。")
        case .shortcut:
            (sourceTitle,targetTitle,sourceExample,targetExample,help)=("整句口令","直接填入的英文","会议确认","Thanks, see you at the meeting!","只说这句口令才会填入预设英文。在长句中提到口令不会触发。")
        }
        guide.stringValue=help
        fromLabel.stringValue=sourceTitle
        toLabel.stringValue=targetTitle
        from.setAccessibilityLabel(sourceTitle)
        to.setAccessibilityLabel(targetTitle)
        from.placeholderString="例如  "+sourceExample
        to.placeholderString="例如  "+targetExample
        window.isDocumentEdited=modified
        save.isEnabled=modified
        message.textColor = .secondaryLabelColor
        message.stringValue=modified ? "尚未保存，按 ⌘S 保存后生效。" : ""
    }

    func controlTextDidChange(_ obj:Notification) {
        if obj.object as? NSTextField === sample {preview()}
        else {changed()}
    }

    private func preview() {
        let input=sample.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        result.string=input.isEmpty ? "" : owner.vocabulary.preview(input)
        result.textColor = .labelColor
        result.scrollRangeToVisible(NSRange(location:0,length:0))
    }

    @objc private func refreshList() {
        let all=owner.vocabulary.entries
        let needle=search.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        let selected=filter.indexOfSelectedItem
        filtered=all.filter { entry in
            (selected<=0 || entry.kind==VocabularyKind.allCases[selected-1]) &&
            (needle.isEmpty || entry.source.localizedCaseInsensitiveContains(needle) || entry.target.localizedCaseInsensitiveContains(needle))
        }
        count.stringValue=filtered.count == all.count ? "共 \(all.count) 条" : "\(filtered.count) / \(all.count) 条"
        empty.stringValue=all.isEmpty ? "还没有词条\n\n在右侧填写并保存第一条" : "没有匹配的词条"
        empty.isHidden = !filtered.isEmpty
        updating=true
        defer {updating=false}
        table.reloadData()
        if let row=filtered.firstIndex(where:{$0.id==original?.id}) {
            table.selectRowIndexes(IndexSet(integer:row),byExtendingSelection:false)
            table.scrollRowToVisible(row)
        } else {table.deselectAll(nil)}
    }

    func numberOfRows(in tableView:NSTableView)->Int {filtered.count}
    func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int)->NSView? {
        let item=filtered[row]
        let cell=NSTableCellView()
        func label(_ text:String,_ frame:NSRect,_ font:NSFont,_ color:NSColor)->NSTextField {
            let label=NSTextField(labelWithString:text)
            label.frame=frame
            label.font=font
            label.textColor=color
            label.lineBreakMode = .byTruncatingTail
            cell.addSubview(label)
            return label
        }
        let width=tableColumn?.width ?? 250
        cell.textField=label(item.source,NSRect(x:8,y:26,width:width-95,height:21),
                             .systemFont(ofSize:14,weight:.semibold),item.enabled ? .labelColor : .secondaryLabelColor)
        let caption=label(item.enabled ? item.kind.title : "已停用",NSRect(x:width-84,y:27,width:73,height:18),
                          .systemFont(ofSize:11,weight:.medium),.secondaryLabelColor)
        caption.alignment = .right
        _=label(item.target,NSRect(x:8,y:4,width:width-19,height:21),.systemFont(ofSize:13),.secondaryLabelColor)
        return cell
    }

    private func canLeaveDraft()->Bool {
        guard modified else {return true}
        let alert=NSAlert()
        alert.messageText="放弃尚未保存的修改？"
        alert.informativeText="选择「继续编辑」可返回词条，保存后再离开。"
        alert.addButton(withTitle:"继续编辑")
        alert.addButton(withTitle:"放弃修改")
        return alert.runModal() == .alertSecondButtonReturn
    }

    func tableView(_ tableView:NSTableView,shouldSelectRow row:Int)->Bool {
        updating || filtered[row].id==original?.id || canLeaveDraft()
    }

    func tableViewSelectionDidChange(_ notification:Notification) {
        guard !updating,filtered.indices.contains(table.selectedRow) else {return}
        let item=filtered[table.selectedRow]
        if item.id != original?.id {load(item)}
    }

    @objc private func addEntry() {
        guard canLeaveDraft() else {return}
        load(nil)
        refreshList()
        window.makeFirstResponder(from)
    }

    private func persist(_ next:Vocabulary,select id:UUID?,notice:String) {
        do {
            try owner.applyVocabulary(next)
            let saved=owner.vocabulary.entries.first { $0.id==id }
            load(saved)
            if saved != nil,filter.indexOfSelectedItem>0,kind != VocabularyKind.allCases[filter.indexOfSelectedItem-1] {
                filter.selectItem(at:0)
            }
            refreshList()
            if saved != nil && table.selectedRow<0 {
                search.stringValue=""
                refreshList()
            }
            preview()
            message.textColor = .systemGreen
            message.stringValue=notice
        } catch {
            message.textColor = .systemRed
            message.stringValue=error.localizedDescription
        }
    }

    @objc private func saveEntry() {
        window.makeFirstResponder(nil)
        var next=owner.vocabulary
        var entry=VocabularyEntry(kind:kind,source:from.stringValue,target:to.stringValue,enabled:enabled.state == .on)
        if let original,let index=next.entries.firstIndex(where:{$0.id==original.id}) {
            entry.id=original.id
            next.entries[index]=entry
        } else {next.entries.append(entry)}
        let notice=demo ? "已应用到本次试用，关闭后重置。" : "已保存，下次口述时生效。"
        persist(next,select:entry.id,notice:entry.enabled ? notice : "已保存，词条已停用。")
    }

    @objc private func deleteEntry() {
        guard let original else {return}
        let alert=NSAlert()
        alert.messageText="删除「\(original.source)」？"
        alert.informativeText=modified ? "此操作也会丢弃这条词条尚未保存的修改。" : "删除后，这条规则将不再生效。"
        alert.addButton(withTitle:"取消")
        alert.addButton(withTitle:"删除")
        guard alert.runModal() == .alertSecondButtonReturn else {return}
        var next=owner.vocabulary
        next.entries.removeAll { $0.id==original.id }
        persist(next,select:nil,notice:"词条已删除。")
    }

    @objc private func done() {window.performClose(nil)}
    func windowShouldClose(_ sender:NSWindow)->Bool {canLeaveDraft()}
    func windowWillClose(_ notification:Notification) {
        window.makeFirstResponder(nil)
        sample.stringValue=""
        result.string=""
        search.stringValue=""
        load(nil)
        owner.vocabularyEditorDidClose()
    }
}
