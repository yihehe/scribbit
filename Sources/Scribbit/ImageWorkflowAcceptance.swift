import AppKit
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
import WebKit
import ScribbitCore

extension RichEditorSmoke {
    /// Opt-in actual WebKit/native/disk boundary. This compiles in normal builds
    /// but runs ONLY through the explicitly authorized rich GUI harness. Folder
    /// and chooser callbacks select synthetic fixture URLs; this is NOT native
    /// picker/OS-permission or physical clipboard acceptance.
    @MainActor
    func verifyImageWorkflow() async throws {
        let directory=output.appendingPathComponent("image-workflow-\(UUID().uuidString)")
        let copyDirectory=directory.appendingPathComponent("portable-copy")
        try FileManager.default.createDirectory(at:copyDirectory,withIntermediateDirectories:true)
        let context=CGContext(data:nil,width:4,height:3,bitsPerComponent:8,bytesPerRow:16,
            space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red:0.2,green:0.7,blue:0.4,alpha:0.5))
        context.fill(CGRect(x:0,y:0,width:4,height:3))
        let input=NSMutableData(), destination=CGImageDestinationCreateWithData(input,UTType.png.identifier as CFString,1,nil)!
        CGImageDestinationAddImage(destination,context.makeImage()!,nil)
        try require(CGImageDestinationFinalize(destination),"Synthetic image encoding failed")
        let inputURL=directory.appendingPathComponent("input.png"), note=directory.appendingPathComponent("ImageNote.md")
        try (input as Data).write(to:inputURL,options:.withoutOverwriting)
        let bom=Data([0xEF,0xBB,0xBF])
        try (bom + Data("- before\r\n".utf8)).write(to:note,options:.withoutOverwriting)
        let editor=RichMarkdownEditor(imagesEnabled:true), model=NoteModel()
        let panel=NotePanel(contentRect:CGRect(x:140,y:140,width:640,height:420),styleMask:[.titled,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed=false;panel.contentView=editor.createView();panel.makeKeyAndOrderFront(nil)
        defer {editor.invalidate();panel.orderOut(nil)}
        editor.imageFolderGrant={ requested,_,_ in
            let parent=requested.deletingLastPathComponent()
            guard parent.standardizedFileURL.path == directory.standardizedFileURL.path || parent.standardizedFileURL.path == copyDirectory.standardizedFileURL.path else { throw ImageAssetError.invalidGrant }
            return ImageFolderAuthorization.Lease(url:parent)
        }
        editor.imageChooser={ ImageFolderAuthorization.Lease(url:inputURL) }
        model.captureEditor={ try await editor.capture(inspectionOnly:$0) }
        model.finishEditor={editor.finish($0,source:$1)};model.invalidateEditor={editor.invalidate()}
        model.portableImageCopy={try await editor.portableImageCopy(source:$0,origin:$1,destination:$2)}
        editor.changed={model.editorDidChange($0)};editor.failed={model.error=$0}
        try require(await model.open(note),"Image fixture note open failed")
        await editor.prepare(source:model.text,url:note)
        try require(editor.active,"Image fixture rich admission failed")
        editor.chooseImage()
        try await waitUntil("Native chooser import did not finish") {model.pendingEditorChanges && !editor.importingImage}
        func rendered() async throws -> Bool {
            try await js(editor,"""
                for(let i=0;i<300;i++) {
                  const image=document.querySelector('.scribbit-image img');
                  if(image?.complete && image.naturalWidth > 0) return true;
                  await new Promise(resolve=>setTimeout(resolve,10));
                }
                return false;
                """) as? Bool == true
        }
        try require(try await rendered(),"Native capability preview did not render")
        let oldCapability=try await js(editor,"return document.querySelector('.scribbit-image img').src") as? String
        try require(oldCapability?.hasPrefix("scribbit-asset://preview/") == true,"Preview bypassed capability scheme")
        await model.save()
        try require(model.error == nil,"Image-bearing save failed: \(model.error ?? "unknown")")
        let saved=try Data(contentsOf:note)
        let acceptedBytes=Data(model.text.utf8)
        try require(saved == (acceptedBytes.starts(with:bom) ? acceptedBytes : bom+acceptedBytes),"Disk note differs from native accepted source/fixture BOM")
        try require(!model.text.contains("scribbit-asset:") && model.text.contains(".assets/"),"Capability leaked into Markdown")
        print("RICH_IMAGE_IMPORT_PASS")
        let sources=try await js(editor,"return window.scribbit.analyzeImages(source)",arguments:["source":model.text]) as? [String] ?? []
        try require(sources.count == 1,"Independent fixture expected one image reference")
        let reference=try ManagedImageReference(sources[0])
        let asset=directory.appendingPathComponent(reference.root).appendingPathComponent(reference.filename)
        let assetBytes=try Data(contentsOf:asset)
        try require(SHA256.hash(data:assetBytes).map{String(format:"%02x",$0)}.joined() == reference.hash,"Published asset filename/hash mismatch")
        editor.undo()
        try await waitUntil("Image Undo was not acknowledged"){model.pendingEditorChanges}
        await model.save()
        try require(model.error == nil && !model.text.contains(reference.source),"One-step image Undo did not save")
        try require(try Data(contentsOf:asset) == assetBytes,"Undo deleted its reusable published asset")
        editor.redo()
        try await waitUntil("Image Redo was not acknowledged"){model.pendingEditorChanges}
        await model.save()
        try require(model.error == nil && model.text.contains(reference.source),"Image Redo did not save")
        try require(try Data(contentsOf:note) == saved,"Image history changed saved Markdown bytes")
        print("RICH_IMAGE_HISTORY_PASS")
        try require(await model.close(),"Image fixture close failed")
        editor.releaseClosedDocument()
        try require(await model.open(note),"Image fixture disk reopen failed")
        await editor.prepare(source:model.text,url:note)
        // The page remembers measured sizes by content hash, so the reopened
        // image reserves its box at once and the note's scroll offset stays true.
        let reserved=try await js(editor,"""
            const image=document.querySelector('.scribbit-image img');
            return [image?.getAttribute('width'),image?.getAttribute('height')].join('x');
            """) as? String
        try require(reserved == "4x3","Reopened image did not reserve its measured box before loading: \(reserved ?? "nil")")
        let reopenedRender=try await rendered()
        try require(editor.active && reopenedRender,"Image failed after actual disk reopen")
        let observable=try await js(editor,"""
            const root=document.querySelector('.ProseMirror'), image=root.querySelector('.scribbit-image img');
            return {text:root.textContent,alt:image?.getAttribute('alt'),title:image?.getAttribute('title'),count:root.querySelectorAll('.scribbit-image-view').length};
            """) as? [String:Any]
        try require(observable?["count"] as? Int == 1 && observable?["alt"] as? String == "" && observable?["title"] as? String == "",
                    "Reopened image semantics differ from independent fixture")
        try require((observable?["text"] as? String)?.contains("before") == true,"Surrounding list text was lost")
        print("RICH_IMAGE_DISK_PASS")

        // Synthetic copy/paste through real WebKit and the editor's actual copy
        // handler, with an unselected neighboring preview. Never reads/writes
        // NSPasteboard or claims physical macOS clipboard interoperability.
        let textClipboard=try await js(editor,"""
            const root=document.querySelector('.ProseMirror');
            root.focus();
            const walker=document.createTreeWalker(root,NodeFilter.SHOW_TEXT);
            let text;
            while(walker.nextNode()) {
              if(walker.currentNode.nodeValue.includes('before')) {text=walker.currentNode;break;}
            }
            if(!text)throw new Error('Missing text-copy fixture');
            const range=document.createRange(),offset=text.nodeValue.indexOf('before');
            range.setStart(text,offset);range.setEnd(text,offset+6);
            const selection=window.getSelection();
            selection.removeAllRanges();selection.addRange(range);
            document.dispatchEvent(new Event('selectionchange'));
            await new Promise(resolve=>setTimeout(resolve,40));
            const formats={},copy=new Event('copy',{bubbles:true,cancelable:true});
            Object.defineProperty(copy,'clipboardData',{value:{
              clearData(){},setData:(kind,value)=>{formats[kind]=value;}
            }});
            root.dispatchEvent(copy);
            if(formats['text/plain']!=='before'||!formats['text/html']||
               /<(img|picture|svg|image)\\b|scribbit-asset:/i.test(formats['text/html']))return false;
            const before=root.textContent,imageCount=root.querySelectorAll('.scribbit-image-view').length;
            const paste=new Event('paste',{bubbles:true,cancelable:true});
            Object.defineProperty(paste,'clipboardData',{value:{
              files:[],getData:kind=>formats[kind]??''
            }});
            root.dispatchEvent(paste);
            return paste.defaultPrevented&&root.textContent===before&&
              root.querySelectorAll('.scribbit-image-view').length===imageCount;
            """) as? Bool == true
        try require(textClipboard && model.error == nil,"Text-only same-note image-candidate copy/paste failed")
        await model.save()
        let afterTextClipboard=try Data(contentsOf:note)
        try require(model.error == nil && afterTextClipboard == saved,"Text-only copy/paste changed image-bearing disk semantics")
        print("RICH_IMAGE_TEXT_CLIPBOARD_PASS")

        // Same-page provenance resolves a retained Slice; native independently
        // verifies the existing grant and hash bytes before insertion.
        let imageClipboardStarted=try await js(editor,"""
            const root=document.querySelector('.ProseMirror'),image=root.querySelector('.scribbit-image-view');
            root.focus();
            const selection=window.getSelection(),range=document.createRange();
            range.selectNode(image);selection.removeAllRanges();selection.addRange(range);
            document.dispatchEvent(new Event('selectionchange'));
            await new Promise(resolve=>setTimeout(resolve,40));
            const formats={},copy=new Event('copy',{bubbles:true,cancelable:true});
            Object.defineProperty(copy,'clipboardData',{value:{
              clearData(){},setData:(kind,value)=>{formats[kind]=value;}
            }});
            root.dispatchEvent(copy);
            if(!formats['text/html']?.includes('data-scribbit-image-copy')||
                formats['text/html'].includes('scribbit-asset:'))return false;
            const walker=document.createTreeWalker(root,NodeFilter.SHOW_TEXT);
            let text;while(walker.nextNode()){if(walker.currentNode.nodeValue.includes('before')){text=walker.currentNode;break;}}
            if(!text)return false;
            range.setStart(text,text.nodeValue.length);range.collapse(true);
            selection.removeAllRanges();selection.addRange(range);
            document.dispatchEvent(new Event('selectionchange'));
            await new Promise(resolve=>setTimeout(resolve,40));
            const paste=new Event('paste',{bubbles:true,cancelable:true});
            Object.defineProperty(paste,'clipboardData',{value:{files:[],getData:kind=>formats[kind]??''}});
            root.dispatchEvent(paste);
            return paste.defaultPrevented;
            """) as? Bool == true
        try require(imageClipboardStarted,"Same-note image-copy provenance was not emitted")
        try await waitUntil("Same-note image paste native verification did not finish"){model.pendingEditorChanges && !editor.importingImage}
        await model.save()
        try require(model.error == nil,"Same-note image paste failed to save")
        let pastedSources=try await js(editor,"return window.scribbit.analyzeImages(source)",arguments:["source":model.text]) as? [String] ?? []
        let pastedCount=try await js(editor,"return document.querySelectorAll('.scribbit-image-view').length") as? Int
        try require(pastedCount == 2 && Set(pastedSources) == [reference.source],"Same-note image paste changed reference semantics")
        editor.undo()
        try await waitUntil("Same-note image paste Undo not acknowledged"){model.pendingEditorChanges}
        await model.save()
        let afterImagePasteUndo=try Data(contentsOf:note)
        try require(model.error == nil && afterImagePasteUndo == saved,"Same-note image paste was not one Undo")
        editor.redo()
        try await waitUntil("Same-note image paste Redo not acknowledged"){model.pendingEditorChanges}
        await model.save()
        let redoCount=try await js(editor,"return document.querySelectorAll('.scribbit-image-view').length") as? Int
        try require(model.error == nil && redoCount == 2,"Same-note image paste Redo failed")
        editor.undo()
        try await waitUntil("Same-note image paste fixture restore not acknowledged"){model.pendingEditorChanges}
        await model.save()
        let afterImagePasteRestore=try Data(contentsOf:note)
        try require(model.error == nil && afterImagePasteRestore == saved,"Same-note paste fixture baseline changed")
        print("RICH_IMAGE_SAME_NOTE_CLIPBOARD_PASS")

        let copy=copyDirectory.appendingPathComponent("Renamed.md")
        await model.saveCopy(to:copy)
        try require(model.error == nil,"Portable image copy failed")
        try require(try Data(contentsOf:copy) == saved,"Portable copy changed Markdown bytes")
        let copiedAsset=copyDirectory.appendingPathComponent(reference.root).appendingPathComponent(reference.filename)
        try require(try Data(contentsOf:copiedAsset) == assetBytes,"Portable copy omitted/changed asset")
        let copyEditor=RichMarkdownEditor(imagesEnabled:true)
        copyEditor.imageFolderGrant=editor.imageFolderGrant
        panel.contentView=copyEditor.createView()
        await copyEditor.prepare(source:String(data:saved,encoding:.utf8)!,url:copy)
        try require(copyEditor.active,"Portable copy rich reopen rejected")
        let copyRendered=try await js(copyEditor,"""
            for(let i=0;i<300;i++) { const image=document.querySelector('.scribbit-image img');
              if(image?.complete&&image.naturalWidth>0)return true;await new Promise(r=>setTimeout(r,10)); }
            return false;
            """) as? Bool == true
        try require(copyRendered,"Cross-parent copy did not render independently")
        copyEditor.invalidate();panel.contentView=editor.web
        let sameParent=directory.appendingPathComponent("OtherName.md")
        await model.saveCopy(to:sameParent)
        try require(try Data(contentsOf:sameParent) == saved,"Same-parent copy changed references")
        print("RICH_IMAGE_COPY_PASS")
        try require(await model.changeEditorMode(toRich:false,importRich:{_,_ in false},activateSource:{editor.deactivateToSource()}),"Image source-mode switch failed")
        let changedReference=try ManagedImageReference(root:"SourceEdited.assets",hash:String(repeating:"b",count:64))
        model.text=model.text.replacingOccurrences(of:reference.source,with:changedReference.source)
        let sourceCopy=copyDirectory.appendingPathComponent("CurrentSourceMissing.md")
        await model.saveCopy(to:sourceCopy)
        try require(model.error != nil && !FileManager.default.fileExists(atPath:sourceCopy.path),"Source-mode copy used stale rich image inventory")
        try require(try Data(contentsOf:note) == saved,"Source-mode copy changed original baseline")
        model.text=String(data:saved,encoding:.utf8)!
        try require(await model.changeEditorMode(toRich:true,importRich:{source,url in await editor.prepare(source:source,url:url);return editor.active},activateSource:{}),"Image source-to-rich restore failed")
        print("RICH_IMAGE_SOURCE_COPY_PASS")

        // Real native text session conflict: asset publication must not weaken it.
        _ = try await js(editor,"""
            const root=document.querySelector('.ProseMirror'), walker=document.createTreeWalker(root,NodeFilter.SHOW_TEXT);
            let text;while(walker.nextNode()){if(walker.currentNode.nodeValue.includes('before')){text=walker.currentNode;break;}}
            if(!text)throw new Error('Missing fixture text node');text.nodeValue+=' conflict';
            """)
        try await waitUntil("Image-bearing DOM edit was not acknowledged"){model.pendingEditorChanges}
        let external=Data("External fixture replacement\n".utf8)
        try external.write(to:note,options:.atomic)
        await model.save()
        try require(model.error != nil && model.isDirty,"Image-bearing conflict was not retained")
        try require(try Data(contentsOf:note) == external,"Image-bearing conflict overwrote disk")
        try require(try Data(contentsOf:asset) == assetBytes,"Conflict deleted published image")
        print("RICH_IMAGE_CONFLICT_PASS")
        try saved.write(to:note,options:.atomic)
        await model.reload();await editor.prepare(source:model.text,url:note)
        let acknowledged=try await editor.capture();editor.finish(.retained,source:acknowledged ?? "")
        editor.webViewWebContentProcessDidTerminate(editor.web);editor.restore()
        try await waitUntil("Image checkpoint recovery failed"){!editor.needsRecovery}
        try require(try await rendered(),"Recovered capability did not render")
        let renewed=try await js(editor,"return document.querySelector('.scribbit-image img').src") as? String
        try require(renewed != oldCapability,"Recovery reused an old preview capability")
        let recovered=try await editor.capture();editor.finish(.retained,source:recovered ?? "")
        try require(recovered == acknowledged,"Image recovery changed Markdown")
        print("RICH_IMAGE_RECOVERY_PASS")

        let cspStart=ProcessInfo.processInfo.systemUptime
        print("RICH_IMAGE_CSP_BEGIN")
        _ = try await js(editor,"""
            const probe={blocked:[],errored:[],images:[]};
            probe.listener=event=>{
              if(['img-src','img-src-elem'].includes(event.effectiveDirective))
                probe.blocked.push(event.blockedURI.split(':')[0]);
            };
            document.addEventListener('securitypolicyviolation',probe.listener);
            probe.blob=URL.createObjectURL(new Blob([new Uint8Array([1,2,3])],{type:'image/png'}));
            probe.images=['https://127.0.0.1:9/blocked.png',file,'data:image/png;base64,AQID',probe.blob].map(src=>{
              const image=document.createElement('img');
              image.addEventListener('error',()=>probe.errored.push(src.split(':')[0]));
              image.src=src;document.body.append(image);return image;});
            window.scribbitCSPProbe=probe;
            return true;
            """,arguments:["file":asset.absoluteString])
        // WebKit may throttle document timers for an occluded fixture window.
        // Collect real CSP events over a native-bounded interval instead of
        // chaining 100 browser timers and hiding the failed scheme until the
        // whole-suite watchdog expires. Policy and expected schemes stay strict.
        try await Task.sleep(nanoseconds:1_000_000_000)
        let denial=try await js(editor,"""
            const probe=window.scribbitCSPProbe;
            const result={
              blocked:[...new Set(probe.blocked)].sort(),
              errored:[...new Set(probe.errored)].sort(),
              noDecodedImages:probe.images.every(image=>image.complete&&image.naturalWidth===0&&image.naturalHeight===0),
              imagePolicy:document.querySelector('meta[http-equiv="Content-Security-Policy"]').content
                .split(';').map(value=>value.trim()).find(value=>value.startsWith('img-src ')),
            };
            probe.images.forEach(image=>image.remove());URL.revokeObjectURL(probe.blob);
            document.removeEventListener('securitypolicyviolation',probe.listener);
            delete window.scribbitCSPProbe;
            return result;
            """) as? [String:Any] ?? [:]
        let deniedSchemes=Set(denial["blocked"] as? [String] ?? [])
        let errorSchemes=Set(denial["errored"] as? [String] ?? [])
        try require(denial["imagePolicy"] as? String == "img-src scribbit-asset:"
                    && deniedSchemes.isSuperset(of:["https","data","blob"]),
                    "CSP denial evidence missing: \(denial), elapsed \(ProcessInfo.processInfo.systemUptime-cspStart) seconds")
        // WKWebView rejects this known-valid local PNG before emitting a CSP
        // violation on this custom-scheme page. Assert actual load failure as
        // well as the exact restrictive policy; don't invent a fourth event or
        // treat invalid image bytes as proof of a local-file access boundary.
        try require(errorSchemes == ["https","file","data","blob"] && denial["noDecodedImages"] as? Bool == true,
                    "Disallowed image source unexpectedly loaded or did not fail: \(denial)")
        print("RICH_IMAGE_FILE_ACCESS_DENIED_PASS")
        print("RICH_IMAGE_CSP_PASS")

        try FileManager.default.removeItem(at:asset)
        await editor.prepare(source:model.text,url:note)
        _ = try await js(editor,"""
            for(let i=0;i<100;i++) {if(document.querySelector('.scribbit-image.unavailable'))break;await new Promise(r=>setTimeout(r,10));}
            const root=document.querySelector('.ProseMirror'), walker=document.createTreeWalker(root,NodeFilter.SHOW_TEXT);
            let text;while(walker.nextNode()){if(walker.currentNode.nodeValue.includes('before')){text=walker.currentNode;break;}}
            if(!text)throw new Error('Missing fixture text');text.nodeValue+=' missing-safe';
            """)
        try await waitUntil("Missing-image text edit was not acknowledged"){model.pendingEditorChanges}
        await model.save()
        try require(model.error == nil && model.text.contains(reference.source),"Missing asset blocked text save or removed reference")
        let failedCopy=copyDirectory.appendingPathComponent("MissingAsset.md")
        await model.saveCopy(to:failedCopy)
        try require(model.error != nil && !FileManager.default.fileExists(atPath:failedCopy.path),"Portable copy silently omitted missing image")
        print("RICH_IMAGE_MISSING_PASS")
    }
}
