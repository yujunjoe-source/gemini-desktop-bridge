#define main gemini_bridge_original_main
#import "ax.m"
#undef main

static NSString *actionFor(AXUIElementRef e, NSArray<NSString *> *labels) {
    CFArrayRef raw=NULL;
    if(AXUIElementCopyActionNames(e,&raw)!=kAXErrorSuccess||!raw)return nil;
    NSArray *names=CFBridgingRelease(raw);
    for(NSString *name in names){
        CFStringRef rawDesc=NULL;
        AXUIElementCopyActionDescription(e,(__bridge CFStringRef)name,&rawDesc);
        NSString *display=rawDesc?CFBridgingRelease(rawDesc):@"";
        for(NSString *label in labels) if([name caseInsensitiveCompare:label]==NSOrderedSame||[display caseInsensitiveCompare:label]==NSOrderedSame)return name;
    }
    return nil;
}
static NSArray *actionNames(AXUIElementRef e){
    CFArrayRef raw=NULL;
    if(AXUIElementCopyActionNames(e,&raw)!=kAXErrorSuccess||!raw)return @[];
    return CFBridgingRelease(raw);
}
int main(int argc,const char *argv[]){@autoreleasepool {
    if(argc!=3)return fail(@"Usage: media-export JOB_ID absolute_output_png_path");
    NSString *job=@(argv[1]),*output=@(argv[2]);
    NSRegularExpression *re=[NSRegularExpression regularExpressionWithPattern:@"^[a-f0-9]{32}$" options:0 error:nil];
    if([re numberOfMatchesInString:job options:0 range:NSMakeRange(0,job.length)]!=1)return fail(@"Invalid job ID.");
    NSString *dir=[output stringByDeletingLastPathComponent]; 
    NSString *root=NSProcessInfo.processInfo.environment[@"GEMINI_BRIDGE_ROOT"];
    if(!root.length)root=[[[NSFileManager defaultManager] currentDirectoryPath] stringByAppendingPathComponent:@"spool"];
    NSString *expected=[[[[root stringByStandardizingPath] stringByAppendingPathComponent:@"jobs"] stringByAppendingPathComponent:job] stringByAppendingPathComponent:@"artifacts"];
    if(![dir isEqualToString:expected] || ![[output pathExtension].lowercaseString isEqualToString:@"png"]||[[NSFileManager defaultManager] fileExistsAtPath:output])return fail(@"Only a new PNG in exact job artifact directory is permitted.");
    if(!AXIsProcessTrusted())return fail(@"Accessibility permission missing.");
    NSArray *apps=[NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.google.GeminiMacOS"];
    if(apps.count!=1)return fail(@"No unique Gemini process.");
    AXUIElementRef app=AXUIElementCreateApplication([apps[0] processIdentifier]);
    NSString *marker=[@"BRIDGE_JOB_" stringByAppendingString:job];
    NSDictionary *state=snapshot(app,marker);
    if(![state[@"matched"] boolValue]||[state[@"running"] boolValue]||![state[@"image_present"] boolValue])return fail(@"Current completed image task identity could not be confirmed.");
    AXUIElementRef w=win(app);
    AXUIElementRef img=find(w,^BOOL(AXUIElementRef e){ return contains(ident(e),@"ImageGenerationCell.ImageView");});
    if(w)CFRelease(w);
    if(!img)return fail(@"Image element not found.");
    NSString *copy=actionFor(img,@[@"复制图片",@"Copy image",@"Copy Image"]);
    NSString *more=actionFor(img,@[@"更多选项",@"More options",@"More Options"]);
    if(!copy&&!more){emit(@{@"ok":@NO,@"error":@"Native image copy or more-options action unavailable",@"actions":actionNames(img)});CFRelease(img);return 1;}
    NSPasteboard *pb=NSPasteboard.generalPasteboard;
    NSInteger oldCount=pb.changeCount;
    NSMutableArray *saved=[NSMutableArray array];
    // Preserve pasteboard data solely in process memory; never print it or save it to disk.
    for(NSPasteboardItem *old in pb.pasteboardItems){
        NSPasteboardItem *item=[NSPasteboardItem new];
        for(NSPasteboardType type in old.types){
            NSData *d=[old dataForType:type]; if(!d || ![item setData:d forType:type]){CFRelease(img);return fail(@"Cannot safely preserve clipboard; export aborted.");}
        }
        [saved addObject:item];
    }
    if(pb.changeCount!=oldCount){CFRelease(img);return fail(@"Clipboard changed before export; abort.");}
    [NSThread sleepForTimeInterval:1.5];
    AXError hit=kAXErrorFailure, copyErr=kAXErrorFailure, moreErr=kAXErrorFailure;
    NSArray *allActs=actionNames(img);
    BOOL appActive=[apps[0] isActive];
    if(copy) {
        copyErr=AXUIElementPerformAction(img,(__bridge CFStringRef)copy);
        hit=copyErr;
        if(copyErr==kAXErrorSuccess){
            NSDate *d1=[NSDate dateWithTimeIntervalSinceNow:8];
            while(pb.changeCount==oldCount&&[d1 timeIntervalSinceNow]>0)[NSThread sleepForTimeInterval:0.15];
        }
    }
    if(pb.changeCount==oldCount && more){
        moreErr=AXUIElementPerformAction(img,(__bridge CFStringRef)more);
        if(moreErr==kAXErrorSuccess){
            AXUIElementRef item=waitFind(app,^BOOL(AXUIElementRef e){NSString *d=[desc(e) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];return [ident(e) isEqualToString:@"performHandler"]&&([d isEqualToString:@"复制"]||[d caseInsensitiveCompare:@"Copy"]==NSOrderedSame||[d isEqualToString:@"复制图片"]||[d caseInsensitiveCompare:@"Copy image"]==NSOrderedSame);},5);
            if(item){hit=AXUIElementPerformAction(item,kAXPressAction);CFRelease(item);}
            NSDate *d2=[NSDate dateWithTimeIntervalSinceNow:5];
            while(pb.changeCount==oldCount&&[d2 timeIntervalSinceNow]>0)[NSThread sleepForTimeInterval:0.15];
        }
    }
    CFRelease(img);
    if(pb.changeCount==oldCount){
        emit(@{@"ok":@NO,@"error":@"No image copied.",@"app_active":@(appActive),@"copy_action":copy?:@"",@"more_action":more?:@"",@"copy_err":@(copyErr),@"more_err":@(moreErr),@"actions":allActs});
        return 1;
    }
    NSInteger newCount=pb.changeCount;
    NSData *data=[pb dataForType:NSPasteboardTypePNG];
    if(!data){
        NSData *tiff=[pb dataForType:NSPasteboardTypeTIFF];
        NSBitmapImageRep *rep=tiff?[NSBitmapImageRep imageRepWithData:tiff]:nil;
        if(rep)data=[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    }
    if(pb.changeCount==newCount){
        [pb clearContents];
        if(saved.count)[pb writeObjects:saved];
    }else return fail(@"Clipboard changed during export; no file written and clipboard not overwritten.");
    if(!data.length)return fail(@"Copied payload was not PNG/TIFF.");
    NSBitmapImageRep *check=[NSBitmapImageRep imageRepWithData:data];
    if(!check||check.pixelsWide<=0||check.pixelsHigh<=0)return fail(@"Image data invalid.");
    NSError *err=nil;
    if(![data writeToFile:output options:NSDataWritingWithoutOverwriting error:&err])return fail(@"Failed to write image.");
    emit(@{@"ok":@YES,@"path":output,@"bytes":@(data.length),@"width":@(check.pixelsWide),@"height":@(check.pixelsHigh)});
    return 0;
}}
