// What Windows shows in Onkey.exe's Properties > Details and in Task Manager. A program
// with no name, publisher or version looks suspicious to antivirus and SmartScreen, so
// keep these filled in. The version comes from Program.Version, so it never drifts.
using System.Reflection;
using System.Runtime.InteropServices;

[assembly: AssemblyTitle("Onkey")]
[assembly: AssemblyDescription("Onkey desktop pet")]
[assembly: AssemblyCompany("nolpearce")]
[assembly: AssemblyProduct("Onkey")]
[assembly: AssemblyCopyright("Onkey by nolpearce, from an idea by Nobey One")]
[assembly: AssemblyVersion(OnkeyDesktopPet.Program.Version + ".0")]
[assembly: AssemblyFileVersion(OnkeyDesktopPet.Program.Version + ".0")]
[assembly: AssemblyInformationalVersion(OnkeyDesktopPet.Program.Version)]
[assembly: ComVisible(false)]
