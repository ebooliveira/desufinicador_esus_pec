// Instalador do Desunificador e-SUS (código aberto, licença MIT).
// Extrai os arquivos do programa (embutidos como pacote.zip) numa pasta temporária
// e roda o instalar.ps1. Compilado pelo empacotar.ps1 com o csc.exe do .NET Framework.
using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;

[assembly: AssemblyTitle("Instalador do Desunificador e-SUS")]
[assembly: AssemblyProduct("Desunificador e-SUS")]
[assembly: AssemblyDescription("Separa cadastros unificados por engano no e-SUS APS PEC")]
[assembly: AssemblyCopyright("Licença MIT")]
[assembly: AssemblyVersion("1.0.0.0")]
[assembly: AssemblyFileVersion("1.0.0.0")]

static class Instalador
{
    static int Main(string[] args)
    {
        string pasta = Path.Combine(Path.GetTempPath(), "DesunificadorInstalador_" + Guid.NewGuid().ToString("N").Substring(0, 8));
        try
        {
            Directory.CreateDirectory(pasta);
            using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("pacote.zip"))
            using (ZipArchive zip = new ZipArchive(s, ZipArchiveMode.Read))
            {
                foreach (ZipArchiveEntry e in zip.Entries)
                {
                    if (string.IsNullOrEmpty(e.Name)) continue;
                    string destino = Path.GetFullPath(Path.Combine(pasta, e.FullName));
                    if (!destino.StartsWith(pasta, StringComparison.OrdinalIgnoreCase)) continue;
                    Directory.CreateDirectory(Path.GetDirectoryName(destino));
                    using (Stream origem = e.Open())
                    using (FileStream arq = File.Create(destino)) { origem.CopyTo(arq); }
                }
            }

            string argumentos = "-NoProfile -ExecutionPolicy Bypass -File \"" + Path.Combine(pasta, "instalar.ps1") + "\"";
            foreach (string a in args) argumentos += " \"" + a.Replace("\"", "") + "\"";

            string ps = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe");
            ProcessStartInfo psi = new ProcessStartInfo(ps, argumentos);
            psi.UseShellExecute = false;
            psi.WorkingDirectory = pasta;
            using (Process p = Process.Start(psi))
            {
                p.WaitForExit();
                return p.ExitCode;
            }
        }
        catch (Exception ex)
        {
            Console.WriteLine();
            Console.WriteLine("  Não foi possível instalar: " + ex.Message);
            Console.WriteLine("  Pressione Enter para fechar.");
            try { Console.ReadLine(); } catch { }
            return 1;
        }
        finally
        {
            try { Directory.Delete(pasta, true); } catch { }
        }
    }
}
