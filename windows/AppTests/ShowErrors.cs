using System.Windows.Forms;

namespace System.Runtime.CompilerServices
{
    // .NET Framework doesn't have it, but the compiler only looks for the name.
    [AttributeUsage(AttributeTargets.Method)]
    internal sealed class ModuleInitializerAttribute : Attribute { }
}

namespace InterTwin.AppTests
{
    internal static class ShowErrors
    {
        /// <summary>Otherwise an error in a window opens a dialog that nobody sees, and its cause is lost.</summary>
        [System.Runtime.CompilerServices.ModuleInitializer]
        internal static void Prepare() => Application.SetUnhandledExceptionMode(UnhandledExceptionMode.ThrowException, threadScope: false);
    }
}
