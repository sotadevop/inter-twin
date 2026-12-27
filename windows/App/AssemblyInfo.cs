using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;

[assembly: InternalsVisibleTo("InterTwin.AppTests")]

// Load Windows functions only from the Windows folder. Otherwise a fake "dwmapi.dll" next to InterTwin.exe,
// for example in Downloads, would run inside InterTwin.
[assembly: DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
