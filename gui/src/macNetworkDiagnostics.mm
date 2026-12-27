#include "macNetworkDiagnostics.h"

#import <Foundation/Foundation.h>
#import <Security/Security.h>

QString macNetworkSignatureDiagnostics()
{
    NSString *usage = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"NSLocalNetworkUsageDescription"];
    const QString usage_line = usage.length > 0 ? QStringLiteral("present") : QStringLiteral("MISSING");

    SecCodeRef code = NULL;
    OSStatus status = SecCodeCopySelf(kSecCSDefaultFlags, &code);
    if (status != errSecSuccess || !code)
        return QStringLiteral("Local Network usage description: %1\nCode signature: unavailable (%2)\n")
            .arg(usage_line).arg(static_cast<int>(status));

    CFDictionaryRef info = NULL;
    status = SecCodeCopySigningInformation(code, kSecCSDefaultFlags, &info);
    QString identifier;
    QString authority;
    if (status == errSecSuccess && info) {
        CFStringRef ident = (CFStringRef)CFDictionaryGetValue(info, kSecCodeInfoIdentifier);
        if (ident)
            identifier = QString::fromNSString((__bridge NSString *)ident);
        CFArrayRef certs = (CFArrayRef)CFDictionaryGetValue(info, kSecCodeInfoCertificates);
        if (certs && CFArrayGetCount(certs) > 0) {
            SecCertificateRef cert = (SecCertificateRef)CFArrayGetValueAtIndex(certs, 0);
            CFStringRef common_name = NULL;
            if (SecCertificateCopyCommonName(cert, &common_name) == errSecSuccess && common_name) {
                authority = QString::fromNSString((__bridge NSString *)common_name);
                CFRelease(common_name);
            }
        }
        CFRelease(info);
    }
    CFRelease(code);

    if (authority.isEmpty())
        authority = QStringLiteral("ad-hoc / unknown");

    return QStringLiteral("Local Network usage description: %1\nCode signature: %2 (%3)\n"
                          "Local Network grant: no public read API; EPERM in the session log means macOS blocked LAN access\n")
        .arg(usage_line, authority, identifier.isEmpty() ? QStringLiteral("-") : identifier);
}
