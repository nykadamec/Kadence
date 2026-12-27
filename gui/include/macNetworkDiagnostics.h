#ifndef MAC_NETWORK_DIAGNOSTICS_H
#define MAC_NETWORK_DIAGNOSTICS_H

#include <QString>

// macOS has no public API to read the Local Network privacy grant itself. This
// reports the Info.plist usage description and code signature facts that decide
// whether macOS can prompt for it; an EPERM in the session log means the grant
// was denied.
QString macNetworkSignatureDiagnostics();

#endif
