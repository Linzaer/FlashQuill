// Keep the key in a pipe until imported into the current user's keychain.
#import <Foundation/Foundation.h>
#import <Security/Security.h>

static void check(OSStatus status) {
    if (status==errSecSuccess) return;
    NSLog(@"XASR identity import: %@ (%d)", CFBridgingRelease(SecCopyErrorMessageString(status,NULL)),(int)status);
    exit(1);
}

int main(int argc, const char **argv) { @autoreleasepool {
    if (argc!=2) return 2;
    SecKeychainRef keychain=NULL;
    check(SecKeychainOpen(argv[1],&keychain));
    SecTrustedApplicationRef signer=NULL;
    check(SecTrustedApplicationCreateFromPath("/usr/bin/codesign",&signer));
    SecAccessRef access=NULL;
    check(SecAccessCreate(CFSTR("XASR Native Local Development"),
        (__bridge CFArrayRef)@[(__bridge id)signer],&access));
    NSData *input=NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile;
    NSArray *attrs=@[(__bridge id)kSecAttrIsSensitive,(__bridge id)kSecAttrIsPermanent];
    NSArray *usage=@[(__bridge id)kSecAttrCanSign];
    SecItemImportExportKeyParameters params={.version=SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION,
        .flags=kSecKeyImportOnlyOne, .accessRef=access, .keyAttributes=(__bridge CFArrayRef)attrs,
        .keyUsage=(__bridge CFArrayRef)usage};
    SecExternalFormat format=kSecFormatPEMSequence;
    SecExternalItemType type=kSecItemTypeAggregate;
    check(SecItemImport((__bridge CFDataRef)input,NULL,&format,&type,0,&params,keychain,NULL));
    CFRelease(access);
    CFRelease(signer);
    CFRelease(keychain);
    return 0;
} }
