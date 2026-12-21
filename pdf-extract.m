#import <Foundation/Foundation.h>
#import <PDFKit/PDFKit.h>

int main(int argc, const char *argv[]) { @autoreleasepool {
    if (argc < 2) {
        fprintf(stderr, "Usage: pdf-extract file1.pdf [file2.pdf ...]\n");
        return 1;
    }
    NSMutableString *out = [NSMutableString string];
    for (int i = 1; i < argc; i++) {
        NSString *path = @(argv[i]);
        NSURL *url = [NSURL fileURLWithPath:path];
        PDFDocument *doc = [[PDFDocument alloc] initWithURL:url];
        if (!doc) {
            fprintf(stderr, "Failed to open PDF: %s\n", argv[i]);
            return 2;
        }
        NSUInteger count = doc.pageCount;
        [out appendFormat:@"\n=== PDF FILE: %@ (%lu pages) ===\n", [path lastPathComponent], (unsigned long)count];
        NSUInteger totalChars = 0;
        for (NSUInteger p = 0; p < count; p++) {
            PDFPage *page = [doc pageAtIndex:p];
            NSString *txt = page.string ?: @"";
            NSString *trimmed = [txt stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            totalChars += trimmed.length;
            [out appendFormat:@"--- Page %lu/%lu ---\n%@\n", (unsigned long)(p + 1), (unsigned long)count, trimmed];
        }
        if (totalChars == 0) {
            [out appendString:@"[SCANNED_OR_EMPTY_PDF]\n"];
        }
    }
    NSData *data = [out dataUsingEncoding:NSUTF8StringEncoding];
    fwrite(data.bytes, 1, data.length, stdout);
    return 0;
}}
