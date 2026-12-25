#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

static NSString *S(id v) { return [v isKindOfClass:NSString.class] ? v : @""; }
static id attr(AXUIElementRef e, CFStringRef key) {
    if (!e) return nil;
    CFTypeRef v = NULL;
    if (AXUIElementCopyAttributeValue(e,key,&v)!=kAXErrorSuccess || !v) return nil;
    return CFBridgingRelease(v);
}
static NSString *desc(AXUIElementRef e) {
    return [@[S(attr(e,kAXTitleAttribute)),S(attr(e,kAXDescriptionAttribute)),S(attr(e,kAXValueAttribute))] componentsJoinedByString:@" "];
}
static NSString *role(AXUIElementRef e) { return S(attr(e,kAXRoleAttribute)); }
static NSString *ident(AXUIElementRef e) { return S(attr(e,CFSTR("AXIdentifier"))); }
static NSArray *children(AXUIElementRef e) {
    id v=attr(e,kAXChildrenAttribute); return [v isKindOfClass:NSArray.class]?v:@[];
}
static BOOL contains(NSString *a,NSString *b) { return [a rangeOfString:b options:NSCaseInsensitiveSearch].location!=NSNotFound; }
static AXUIElementRef find(AXUIElementRef root, BOOL (^match)(AXUIElementRef)) {
    if (!root) return NULL;
    NSMutableArray *q=[NSMutableArray arrayWithObject:(__bridge id)root]; NSUInteger i=0;
    while(i<q.count && i<6000) {
        AXUIElementRef e=(__bridge AXUIElementRef)q[i++];
        if(CFGetTypeID(e)!=AXUIElementGetTypeID()) continue;
        if(match(e)) return (AXUIElementRef)CFRetain(e);
        [q addObjectsFromArray:children(e)];
    }
    return NULL;
}
static AXUIElementRef byID(AXUIElementRef root,NSString *target) {
    return find(root,^BOOL(AXUIElementRef e){return [ident(e) isEqualToString:target];});
}
static AXUIElementRef lastByID(AXUIElementRef root,NSString *target) {
    if (!root) return NULL;
    NSMutableArray *q=[NSMutableArray arrayWithObject:(__bridge id)root]; NSUInteger i=0;
    AXUIElementRef last=NULL;
    while(i<q.count && i<3500) {
        AXUIElementRef e=(__bridge AXUIElementRef)q[i++];
        if(CFGetTypeID(e)!=AXUIElementGetTypeID()) continue;
        if([ident(e) isEqualToString:target]) { if(last) CFRelease(last); last=(AXUIElementRef)CFRetain(e); }
        [q addObjectsFromArray:children(e)];
    }
    return last;
}
static AXUIElementRef win(AXUIElementRef app) {
    id w=attr(app,kAXMainWindowAttribute);
    if(w && CFGetTypeID((__bridge CFTypeRef)w)==AXUIElementGetTypeID() && ![ident((__bridge AXUIElementRef)w) isEqualToString:@"open-panel"]) return (AXUIElementRef)CFRetain((__bridge CFTypeRef)w);
    NSArray *a=attr(app,kAXWindowsAttribute);
    if([a isKindOfClass:NSArray.class]) {
        for(id obj in a) {
            AXUIElementRef cand=(__bridge AXUIElementRef)obj;
            if(![ident(cand) isEqualToString:@"open-panel"] && ![S(attr(cand,kAXTitleAttribute)) isEqualToString:@"打开"] && ![S(attr(cand,kAXTitleAttribute)) isEqualToString:@"Open"]) return (AXUIElementRef)CFRetain(cand);
        }
    }
    return NULL;
}
static AXUIElementRef waitFind(AXUIElementRef app, BOOL (^match)(AXUIElementRef),double secs) {
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:secs];
    do { AXUIElementRef w=win(app); AXUIElementRef e=find(w,match); if(w) CFRelease(w); if(e) return e; [NSThread sleepForTimeInterval:0.25]; } while([deadline timeIntervalSinceNow]>0);
    return NULL;
}
static BOOL press(AXUIElementRef e) { if(!e) return NO; AXError er=AXUIElementPerformAction(e,kAXPressAction); CFRelease(e); return er==kAXErrorSuccess; }
static void sendKey(CGKeyCode key, CGEventFlags flags) {
    CGEventSourceRef src=CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    CGEventRef dn=CGEventCreateKeyboardEvent(src,key,true), up=CGEventCreateKeyboardEvent(src,key,false);
    if(flags){ CGEventSetFlags(dn,flags); CGEventSetFlags(up,flags); }
    CGEventPost(kCGHIDEventTap,dn); CGEventPost(kCGHIDEventTap,up);
    CFRelease(dn); CFRelease(up); CFRelease(src);
}
static NSString *topConversationID(AXUIElementRef app) {
    AXUIElementRef w=win(app); if(!w) return @"";
    AXUIElementRef top=find(w,^BOOL(AXUIElementRef e){ return [ident(e) hasPrefix:@"sidebar.conversation."]; });
    CFRelease(w);
    NSString *cid=top?ident(top):@"";
    if(top) CFRelease(top);
    return cid;
}
static void bringToFront(NSRunningApplication *a, AXUIElementRef app) {
    if (!a) return;
    NSTask *t=[NSTask new];
    t.executableURL=[NSURL fileURLWithPath:@"/usr/bin/open"];
    t.arguments=@[@"-a", @"Gemini"];
    [t launchAndReturnError:nil];
    [t waitUntilExit];
    AXUIElementRef w=win(app);
    if (w) {
        AXUIElementPerformAction(w, kAXRaiseAction);
        CFRelease(w);
    }
    [NSThread sleepForTimeInterval:0.35];
}
static void clickCenter(AXUIElementRef e) {
    if (!e) return;
    AXValueRef posV = (__bridge AXValueRef)attr(e, kAXPositionAttribute);
    AXValueRef sizV = (__bridge AXValueRef)attr(e, kAXSizeAttribute);
    CGPoint p = CGPointZero; CGSize s = CGSizeZero;
    if (posV && sizV && AXValueGetValue(posV, kAXValueCGPointType, &p) && AXValueGetValue(sizV, kAXValueCGSizeType, &s)) {
        CGPoint c = CGPointMake(p.x + s.width/2.0, p.y + s.height/2.0);
        CGEventRef dn = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseDown, c, kCGMouseButtonLeft);
        CGEventRef up = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseUp, c, kCGMouseButtonLeft);
        CGEventPost(kCGHIDEventTap, dn); CGEventPost(kCGHIDEventTap, up);
        CFRelease(dn); CFRelease(up);
    }
}
static NSString *pasteFiles(AXUIElementRef app, NSRunningApplication *geminiApp, AXUIElementRef field, NSArray<NSString *> *paths) {
    NSMutableArray<NSString *> *valid=[NSMutableArray array];
    for(NSString *p in paths) if(p.length) [valid addObject:p];
    if(!valid.count) return nil;
    NSPasteboard *pb=NSPasteboard.generalPasteboard;
    NSInteger oldCount=pb.changeCount;
    NSMutableArray *saved=[NSMutableArray array];
    for(NSPasteboardItem *old in pb.pasteboardItems) {
        NSPasteboardItem *it=[NSPasteboardItem new];
        for(NSPasteboardType t in old.types) {
            NSData *d=[old dataForType:t];
            if(!d || ![it setData:d forType:t]) return @"clipboard_preserve_failed";
        }
        [saved addObject:it];
    }
    if(pb.changeCount!=oldCount) return @"clipboard_changed_before_paste";
    NSString *errMsg=nil;
    NSInteger lastPasteCount=oldCount;
    for(NSString *p in valid) {
        NSURL *u=[NSURL fileURLWithPath:p];
        bringToFront(geminiApp, app);
        clickCenter(field);
        AXUIElementSetAttributeValue(field,kAXFocusedAttribute,kCFBooleanTrue);
        [NSThread sleepForTimeInterval:0.25];
        [pb clearContents];
        if(![pb writeObjects:@[u]]) { errMsg=@"clipboard_write_failed"; break; }
        lastPasteCount=pb.changeCount;
        [NSThread sleepForTimeInterval:0.15];
        sendKey(9, kCGEventFlagMaskCommand); // Cmd+V
        [NSThread sleepForTimeInterval:1.2];
        NSString *fname=[p lastPathComponent];
        NSString *stem=[fname stringByDeletingPathExtension];
        BOOL (^isChip)(AXUIElementRef)=^BOOL(AXUIElementRef e){
            NSString *d=desc(e), *h=S(attr(e,kAXHelpAttribute));
            return contains(d,fname)||contains(d,stem)||contains(h,fname)||contains(h,stem);
        };
        AXUIElementRef chip=waitFind(app,isChip,15);
        if(!chip) { errMsg=[@"chip_not_found:" stringByAppendingString:fname]; break; }
        NSString *cd=desc(chip);
        if(contains(cd,@"重新尝试上传")||contains(cd,@"Retry")) {
            AXUIElementPerformAction(chip,kAXPressAction);
            CFRelease(chip);
            NSDate *rdl=[NSDate dateWithTimeIntervalSinceNow:12];
            BOOL ok=NO;
            do {
                [NSThread sleepForTimeInterval:0.5];
                AXUIElementRef w2=win(app);
                AXUIElementRef c2=find(w2,isChip);
                if(w2) CFRelease(w2);
                if(c2) {
                    NSString *cd2=desc(c2);
                    CFRelease(c2);
                    if(!contains(cd2,@"重新尝试上传") && !contains(cd2,@"Retry")) { ok=YES; break; }
                }
            } while([rdl timeIntervalSinceNow]>0);
            if(!ok) { errMsg=[@"upload_failed:" stringByAppendingString:fname]; break; }
        } else {
            CFRelease(chip);
        }
    }
    if(pb.changeCount==lastPasteCount) {
        [pb clearContents];
        if(saved.count) [pb writeObjects:saved];
    }
    return errMsg;
}
static void emit(NSDictionary *obj) {
    NSData *data=[NSJSONSerialization dataWithJSONObject:obj options:0 error:nil];
    fwrite(data.bytes,1,data.length,stdout); fputc('\n',stdout);
}
static int fail(NSString *msg) { emit(@{@"ok":@NO,@"error":msg}); return 1; }
static AXUIElementRef findPlanConfirm(AXUIElementRef root) {
    return find(root,^BOOL(AXUIElementRef e){
        if(![role(e) isEqualToString:@"AXButton"]) return NO;
        NSString *i=ident(e), *d=desc(e);
        return [i isEqualToString:@"tab_stop_开始研究"]||[i isEqualToString:@"tab_stop_Start research"]||contains(d,@"开始研究")||contains(d,@"Start research");
    });
}
static NSDictionary *snapshot(AXUIElementRef app,NSString *marker) {
    AXUIElementRef w=win(app); if(!w) return @{@"ok":@NO,@"error":@"No unique active Gemini window"};
    AXUIElementRef m=find(w,^BOOL(AXUIElementRef e){
        NSString *r=role(e); return ([r isEqualToString:@"AXHeading"]||[r isEqualToString:@"AXStaticText"]) && contains(desc(e),marker);
    });
    AXUIElementRef stop=byID(w,@"stop_button");
    AXUIElementRef copy=lastByID(w,@"copy-button");
    AXUIElementRef image=find(w,^BOOL(AXUIElementRef e){return contains(ident(e),@"ImageGenerationCell.ImageView");});
    AXUIElementRef video=byID(w,@"video_generation_rich_video");
    AXUIElementRef planBtn=findPlanConfirm(w);
    AXUIElementRef canvasTitle=byID(w,@"canvas-panel-title");
    NSMutableArray *canvasParts=[NSMutableArray array];
    if(canvasTitle) {
        id cp=attr(canvasTitle,kAXParentAttribute);
        if(cp) {
            NSMutableArray *cq=[NSMutableArray arrayWithObject:cp];
            for(NSUInteger i=0;i<cq.count && i<6000;i++) {
                AXUIElementRef e=(__bridge AXUIElementRef)cq[i]; NSString *r=role(e);
                if([r isEqualToString:@"AXStaticText"]||[r isEqualToString:@"AXHeading"]||[r isEqualToString:@"AXTextArea"]) {
                    NSString *v=S(attr(e,kAXValueAttribute)); if(!v.length) v=S(attr(e,kAXTitleAttribute)); if(!v.length) v=S(attr(e,kAXDescriptionAttribute));
                    if(v.length && ![canvasParts containsObject:v]) [canvasParts addObject:v];
                }
                [cq addObjectsFromArray:children(e)];
            }
        }
    }
    // Extract the response cell containing copy-button, never clipboard or unrelated conversation history.
    NSMutableArray *parts=[NSMutableArray array];
    if(copy) {
        id p=attr(copy,kAXParentAttribute); int n=0;
        while(p && n++<12 && ![role((__bridge AXUIElementRef)p) isEqualToString:@"AXCell"] && ![role((__bridge AXUIElementRef)p) isEqualToString:@"AXRow"]) p=attr((__bridge AXUIElementRef)p,kAXParentAttribute);
        if(p) {
            NSMutableArray *q=[NSMutableArray arrayWithObject:p];
            for(NSUInteger i=0;i<q.count && i<1000;i++) {
                AXUIElementRef e=(__bridge AXUIElementRef)q[i]; NSString *r=role(e);
                if([r isEqualToString:@"AXStaticText"]||[r isEqualToString:@"AXHeading"]||[r isEqualToString:@"AXTextArea"]||([r isEqualToString:@"AXButton"] && contains(ident(e),@"code-widget"))) {
                    NSString *v=S(attr(e,kAXValueAttribute)); if(!v.length) v=S(attr(e,kAXTitleAttribute)); if(!v.length) v=S(attr(e,kAXDescriptionAttribute));
                    if(v.length && ![parts containsObject:v]) [parts addObject:v];
                }
                [q addObjectsFromArray:children(e)];
            }
        }
    }
    NSString *canvasText=[canvasParts componentsJoinedByString:@"\n"];
    NSDictionary *ret=@{@"ok":@YES,@"matched":@(m!=NULL),@"running":@(stop!=NULL),@"response_present":@(copy!=NULL),@"image_present":@(image!=NULL),@"video_present":@(video!=NULL),@"plan_confirm_present":@(planBtn!=NULL),@"canvas_present":@(canvasTitle!=NULL && canvasText.length>=500),@"canvas_report":canvasText,@"done_marker":@(contains([parts componentsJoinedByString:@"\n"],[marker stringByReplacingOccurrencesOfString:@"BRIDGE_JOB_" withString:@"BRIDGE_DONE_"])),@"response": [parts componentsJoinedByString:@"\n"],@"window":S(attr(w,kAXTitleAttribute))};
    if(m) CFRelease(m); if(stop) CFRelease(stop); if(copy) CFRelease(copy); if(image) CFRelease(image); if(video) CFRelease(video); if(planBtn) CFRelease(planBtn); if(canvasTitle) CFRelease(canvasTitle); CFRelease(w); return ret;
}
int main(int argc,const char *argv[]) { @autoreleasepool {
    if(argc<2) return fail(@"Usage: gemini-ax probe|submit|status|cancel");
    NSString *cmd=@(argv[1]);
    if(!AXIsProcessTrusted()) return fail(@"Accessibility permission missing. Grant only the local worker/Terminal in System Settings, then restart worker.");
    NSArray *apps=[NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.google.GeminiMacOS"];
    if(apps.count==0 && ([cmd isEqualToString:@"submit"] || [cmd isEqualToString:@"probe"])) {
        NSTask *t=[NSTask new];
        t.executableURL=[NSURL fileURLWithPath:@"/usr/bin/open"];
        t.arguments=@[@"-a", @"Gemini"];
        [t launchAndReturnError:nil];
        NSDate *ldl=[NSDate dateWithTimeIntervalSinceNow:10];
        do {
            [NSThread sleepForTimeInterval:0.4];
            apps=[NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.google.GeminiMacOS"];
        } while(apps.count==0 && [ldl timeIntervalSinceNow]>0);
    }
    if(apps.count!=1) return fail(@"Open Gemini desktop and sign in first; exactly one Gemini process required.");
    NSRunningApplication *a=apps[0]; AXUIElementRef app=AXUIElementCreateApplication(a.processIdentifier);
    AXUIElementSetMessagingTimeout(app,3.0);
    if([cmd isEqualToString:@"submit"] || [cmd isEqualToString:@"probe"]) {
        AXUIElementRef wcheck=win(app);
        if(!wcheck) {
            [a activateWithOptions:0];
            NSTask *t=[NSTask new];
            t.executableURL=[NSURL fileURLWithPath:@"/usr/bin/open"];
            t.arguments=@[@"-a", @"Gemini"];
            [t launchAndReturnError:nil];
            NSDate *wdl=[NSDate dateWithTimeIntervalSinceNow:6];
            do {
                [NSThread sleepForTimeInterval:0.35];
                wcheck=win(app);
            } while(!wcheck && [wdl timeIntervalSinceNow]>0);
        }
        if(wcheck) CFRelease(wcheck);
    }
    if([cmd isEqualToString:@"probe"]) {
        AXUIElementRef w=win(app); if(!w) return fail(@"No active Gemini window");
        emit(@{@"ok":@YES,@"window":S(attr(w,kAXTitleAttribute)),@"pid":@(a.processIdentifier)}); CFRelease(w); return 0;
    }
    if(argc<3) return fail(@"Missing job marker");
    NSString *marker=@(argv[2]);
    if([cmd isEqualToString:@"status"]) {
        NSDictionary *s=snapshot(app,marker);
        NSString *convId=argc>3?@(argv[3]):@"";
        if(![s[@"matched"] boolValue] && convId.length && ![convId isEqualToString:@"none"] && ![s[@"running"] boolValue]) {
            AXUIElementRef w=win(app);
            AXUIElementRef item=byID(w,convId);
            if(w) CFRelease(w);
            if(item) {
                AXUIElementPerformAction(item,kAXPressAction);
                CFRelease(item);
                [NSThread sleepForTimeInterval:0.9];
                s=snapshot(app,marker);
            }
        }
        emit(s);
        return 0;
    }
    if([cmd isEqualToString:@"confirm_plan"]) {
        NSDictionary *s=snapshot(app,marker);
        if(![s[@"matched"] boolValue]||![s[@"plan_confirm_present"] boolValue]) return fail(@"Cannot verify matching Deep Research plan confirm button");
        [NSThread sleepForTimeInterval:1.5];
        AXUIElementRef w=win(app);
        AXUIElementRef btn=findPlanConfirm(w);
        if(w) CFRelease(w);
        if(!btn) return fail(@"Deep Research start button disappeared before press");
        AXUIElementPerformAction(btn, CFSTR("AXScrollToVisible"));
        [NSThread sleepForTimeInterval:0.3];
        // SwiftUI buttons may destroy themselves immediately on press, causing AXPress to return CannotComplete even when the click succeeded.
        AXUIElementPerformAction(btn, kAXPressAction);
        CFRelease(btn);
        NSDate *dl=[NSDate dateWithTimeIntervalSinceNow:15];
        do {
            NSDictionary *s2=snapshot(app,marker);
            if([s2[@"running"] boolValue]||![s2[@"plan_confirm_present"] boolValue]){ emit(@{@"ok":@YES,@"confirmed":@YES}); return 0; }
            [NSThread sleepForTimeInterval:0.5];
        } while([dl timeIntervalSinceNow]>0);
        return fail(@"Deep Research start not confirmed; inspect Gemini manually");
    }
    if([cmd isEqualToString:@"cancel"]) {
        NSDictionary *s=snapshot(app,marker); if(![s[@"matched"] boolValue]||![s[@"running"] boolValue]) return fail(@"Cannot verify matching active task; no cancellation performed");
        AXUIElementRef w=win(app); BOOL ok=press(byID(w,@"stop_button")); if(w)CFRelease(w); if(!ok)return fail(@"Stop button failed"); emit(@{@"ok":@YES});return 0;
    }
    if(![cmd isEqualToString:@"submit"])return fail(@"Unknown operation");
    NSData *data=[[NSFileHandle fileHandleWithStandardInput] readDataToEndOfFile];
    NSString *prompt=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]; if(![prompt hasPrefix:marker])return fail(@"Invalid prompt marker");
    AXUIElementRef w=win(app); if(!w) return fail(@"No unique active window");
    AXUIElementRef busy=byID(w,@"stop_button"); if(busy){CFRelease(busy);CFRelease(w);return fail(@"Gemini already has an active task; avoid interfering");}
    AXUIElementRef draft=find(w,^BOOL(AXUIElementRef e){return [role(e) isEqualToString:@"AXTextArea"] && contains(S(attr(e,kAXHelpAttribute)),@"Gemini") && S(attr(e,kAXValueAttribute)).length>0;});
    if(draft){CFRelease(draft);CFRelease(w);return fail(@"Existing unsent draft detected; do not disturb it");}
    AXUIElementRef newButton=find(w,^BOOL(AXUIElementRef e){return [role(e) isEqualToString:@"AXButton"] && (contains(desc(e),@"发起新对话")||contains(desc(e),@"New chat")||contains(desc(e),@"New conversation"));});
    CFRelease(w); if(!press(newButton))return fail(@"Cannot open new conversation");
    NSString *mode=argc>3?@(argv[3]):@"task";
    NSString *tool=argc>4?@(argv[4]):@"none";
    NSString *folder=argc>5?@(argv[5]):@"none";
    NSString *filesArg=argc>6?@(argv[6]):@"none";
    if(![@[@"task",@"standard"] containsObject:mode] || ![@[@"none",@"image",@"video",@"deep_research"] containsObject:tool]) return fail(@"Unsupported mode/tool");
    if([mode isEqualToString:@"task"] && ([tool isEqualToString:@"video"]||[tool isEqualToString:@"deep_research"]))return fail(@"Requested tool is not present in Task mode; choose standard");
    if(![mode isEqualToString:@"task"] && ![folder isEqualToString:@"none"]) return fail(@"Folder attachment is only available in Task mode");
    NSRunningApplication *prevApp=NSWorkspace.sharedWorkspace.frontmostApplication;
    BOOL taskMode=[mode isEqualToString:@"task"];
    NSString *modeID=taskMode?@"chat-input-mode-assign":@"chat-input-mode-ask";
    BOOL (^isModeField)(AXUIElementRef)=^BOOL(AXUIElementRef e){
        if(![role(e) isEqualToString:@"AXTextArea"])return NO;
        NSString *d=desc(e);
        return taskMode?(contains(d,@"分配任务")||contains(d,@"Assign task")||contains(d,@"Assign a task")):(contains(d,@"问问 Gemini")||contains(d,@"Ask Gemini"));
    };
    AXUIElementRef field=waitFind(app,isModeField,2);
    if(!field) {
        AXUIElementRef toggle=waitFind(app,^BOOL(AXUIElementRef e){return [ident(e) isEqualToString:modeID];},8);
        if(!press(toggle))return fail(@"Cannot select requested mode");
        field=waitFind(app,isModeField,8);
    }
    if(!field)return fail(@"Requested mode input not found; no task submitted");
    if(taskMode && ![folder isEqualToString:@"none"]) {
        [a activateWithOptions:0];
        [NSThread sleepForTimeInterval:0.3];
        AXUIElementRef folderBtn=waitFind(app,^BOOL(AXUIElementRef e){
            return [role(e) isEqualToString:@"AXButton"] && (contains(S(attr(e,kAXDescriptionAttribute)),@"文件夹")||contains(S(attr(e,kAXHelpAttribute)),@"文件夹")||contains(S(attr(e,kAXDescriptionAttribute)),@"Folder"));
        },6);
        if(!folderBtn){CFRelease(field);return fail(@"Task folder button not found; no task submitted");}
        AXUIElementPerformAction(folderBtn,kAXPressAction);
        CFRelease(folderBtn);
        [NSThread sleepForTimeInterval:0.5];
        AXUIElementRef fitem=waitFind(app,^BOOL(AXUIElementRef e){
            if(![role(e) isEqualToString:@"AXMenuItem"]) return NO;
            NSString *t=S(attr(e,kAXTitleAttribute)), *v=S(attr(e,kAXValueAttribute)), *d=S(attr(e,kAXDescriptionAttribute));
            if(contains(t,@"添加新文件夹")||contains(t,@"Add new folder")) return NO;
            return [t isEqualToString:folder]||[v isEqualToString:folder]||[d isEqualToString:folder];
        },6);
        if(!fitem){
            AXUIElementRef wc=win(app);
            AXUIElementRef m=find(wc,^BOOL(AXUIElementRef e){return [role(e) isEqualToString:@"AXMenu"];});
            if(wc) CFRelease(wc);
            if(m){AXUIElementPerformAction(m,kAXCancelAction);CFRelease(m);}
            CFRelease(field);
            return fail(@"Requested folder not found in pre-authorized folder menu; no task submitted");
        }
        AXUIElementPerformAction(fitem,kAXPressAction);
        CFRelease(fitem);
        [NSThread sleepForTimeInterval:0.6];
        if(prevApp && prevApp.processIdentifier!=a.processIdentifier) [prevApp activateWithOptions:0];
    }
    if(![filesArg isEqualToString:@"none"] && filesArg.length) {
        NSArray *paths=[filesArg componentsSeparatedByString:@"\t"];
        NSString *failStep=pasteFiles(app,a,field,paths);
        if(failStep) {
            if(prevApp && prevApp.processIdentifier!=a.processIdentifier) [prevApp activateWithOptions:0];
            CFRelease(field);
            return fail([@"Failed to attach input files: " stringByAppendingString:failStep]);
        }
        if([tool isEqualToString:@"none"] && prevApp && prevApp.processIdentifier!=a.processIdentifier) {
            [prevApp activateWithOptions:0];
        }
    }
    if(![tool isEqualToString:@"none"]){
        CFRelease(field);
        bringToFront(a, app);
        AXUIElementRef attach=waitFind(app,^BOOL(AXUIElementRef e){return [role(e) isEqualToString:@"AXButton"] && (contains(desc(e),@"附加")||contains(desc(e),@"Attach"));},8);
        if(!press(attach)) {
            if(prevApp && prevApp.processIdentifier!=a.processIdentifier) [prevApp activateWithOptions:0];
            return fail(@"Cannot open tools menu");
        }
        BOOL image=[tool isEqualToString:@"image"];
        BOOL deep=[tool isEqualToString:@"deep_research"];
        AXUIElementRef item=waitFind(app,^BOOL(AXUIElementRef e){
            if(![ident(e) isEqualToString:@"didSelect"])return NO;
            if(deep) return contains(desc(e),@"Deep Research")||contains(desc(e),@"深度研究");
            return image?(contains(desc(e),@"生成图片")||contains(desc(e),@"Generate image")||contains(desc(e),@"Create image")):(contains(desc(e),@"生成视频")||contains(desc(e),@"Generate video")||contains(desc(e),@"Create video"));
        },8);
        if(!press(item)) {
            if(prevApp && prevApp.processIdentifier!=a.processIdentifier) [prevApp activateWithOptions:0];
            return fail(@"Requested tool unavailable in selected mode; nothing submitted");
        }
        field=waitFind(app,^BOOL(AXUIElementRef e){
            NSString *d=desc(e);
            if(![role(e) isEqualToString:@"AXTextArea"])return NO;
            if(deep) return contains(d,@"研究")||contains(d,@"Research")||contains(d,@"问问 Gemini")||contains(d,@"Ask Gemini");
            return image?(contains(d,@"描述要创作的图片")||contains(d,@"Describe the image")):(contains(d,@"描述要创作的视频")||contains(d,@"Describe the video"));
        },12);
        if(prevApp && prevApp.processIdentifier!=a.processIdentifier) [prevApp activateWithOptions:0];
        if(!field)return fail(@"Dedicated tool input not found; no task submitted");
    }
    AXError err=AXUIElementSetAttributeValue(field,kAXValueAttribute,(__bridge CFStringRef)prompt);
    NSString *readback=S(attr(field,kAXValueAttribute)); CFRelease(field);
    if(err!=kAXErrorSuccess || ![readback isEqualToString:prompt])return fail(@"Could not verify exact task input; no task submitted");
    AXUIElementRef send=waitFind(app,^BOOL(AXUIElementRef e){return [ident(e) isEqualToString:@"send_button"] && [attr(e,kAXEnabledAttribute) boolValue];},20);
    if(!send)return fail(@"Send button not enabled/found; no task submitted");
    if(!press(send))return fail(@"Send uncertain; inspect Gemini manually, do not retry automatically");
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:12]; do {
        NSDictionary *s=snapshot(app,marker);
        if([s[@"matched"] boolValue] && ([s[@"running"] boolValue]||[s[@"response_present"] boolValue])){
            NSString *cid=topConversationID(app);
            emit(@{@"ok":@YES,@"submitted":@YES,@"conversation_id":cid?:@""});
            return 0;
        }
        [NSThread sleepForTimeInterval:.5];
    }while([deadline timeIntervalSinceNow]>0);
    return fail(@"Submission not confirmed; inspect Gemini manually, do not retry automatically");
}}
