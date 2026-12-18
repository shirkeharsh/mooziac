using System.IO.Compression;
using System.Reflection;
using System.Text.Json;
using Microsoft.Web.WebView2.Core;
using Mooziac.Core.Settings;

namespace Mooziac.Services.YouTube;

/// <summary>
/// Extracts bundled uBlockOriginLite.zip from Mooziac.exe EmbeddedResource to
/// %LOCALAPPDATA%\MooziacTube\Extensions\uBlockOriginLite and registers it with WebView2 Profile.
/// Mirrors WebExtensionManager.swift.
/// </summary>
public sealed class WebExtensionManager
{
    private static readonly Lazy<WebExtensionManager> LazyInstance = new(() => new WebExtensionManager());
    public static WebExtensionManager Shared => LazyInstance.Value;

    private string? _loadedExtensionId;

    public string ExtensionsDirectory =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "MooziacTube", "Extensions");

    public string UBlockDirectory => Path.Combine(ExtensionsDirectory, "uBlockOriginLite");

    private WebExtensionManager() { }

    public async Task EnsureAndAttachAsync(CoreWebView2 core)
    {
        try
        {
            ExtractIfNeeded();
            if (!Directory.Exists(UBlockDirectory) || !File.Exists(Path.Combine(UBlockDirectory, "manifest.json")))
                return;

            var existing = await core.Profile.GetBrowserExtensionsAsync();
            foreach (var ext in existing)
            {
                if (ext.Name.Contains("uBlock", StringComparison.OrdinalIgnoreCase))
                {
                    _loadedExtensionId = ext.Id;
                    bool shouldEnable = SettingsService.Shared.Read(d => d.YouTube.AdBlockEnabled);
                    if (ext.IsEnabled != shouldEnable)
                        await ext.EnableAsync(shouldEnable);
                    return;
                }
            }

            if (!SettingsService.Shared.Read(d => d.YouTube.AdBlockEnabled))
                return;

            var added = await core.Profile.AddBrowserExtensionAsync(UBlockDirectory);
            _loadedExtensionId = added.Id;
        }
        catch
        {
            // Non-fatal if extension API unsupported on older WebView2 builds
        }
    }

    public async Task SetEnabledAsync(CoreWebView2? core, bool enabled)
    {
        if (core is null || string.IsNullOrEmpty(_loadedExtensionId)) return;
        try
        {
            var existing = await core.Profile.GetBrowserExtensionsAsync();
            var target = existing.FirstOrDefault(e => e.Id == _loadedExtensionId);
            if (target is not null)
                await target.EnableAsync(enabled);
        }
        catch { }
    }

    private void ExtractIfNeeded()
    {
        try
        {
            var asm = Assembly.GetExecutingAssembly();
            using var stream = asm.GetManifestResourceStream("Mooziac.Assets.uBlockOriginLite.zip");
            if (stream is null) return;

            if (!Directory.Exists(UBlockDirectory) || !File.Exists(Path.Combine(UBlockDirectory, "manifest.json")))
            {
                Directory.CreateDirectory(UBlockDirectory);
                ZipFile.ExtractToDirectory(stream, UBlockDirectory, overwriteFiles: true);
                return;
            }

            // Version stamp check inside archive vs extracted manifest
            using var zip = new ZipArchive(stream, ZipArchiveMode.Read, leaveOpen: true);
            var entry = zip.GetEntry("manifest.json");
            if (entry is null) return;

            string bundledVer = ReadVersionFromStream(entry.Open()) ?? "";
            string installedVer = ReadVersionFromFile(Path.Combine(UBlockDirectory, "manifest.json")) ?? "";
            if (!string.IsNullOrEmpty(bundledVer) && bundledVer != installedVer)
            {
                try { Directory.Delete(UBlockDirectory, recursive: true); } catch { }
                Directory.CreateDirectory(UBlockDirectory);
                stream.Position = 0;
                ZipFile.ExtractToDirectory(stream, UBlockDirectory, overwriteFiles: true);
            }
        }
        catch { }
    }

    private static string? ReadVersionFromFile(string path)
    {
        try
        {
            using var fs = File.OpenRead(path);
            return ReadVersionFromStream(fs);
        }
        catch { return null; }
    }

    private static string? ReadVersionFromStream(Stream s)
    {
        try
        {
            using var doc = JsonDocument.Parse(s);
            return doc.RootElement.TryGetProperty("version", out var v) ? v.GetString() : null;
        }
        catch { return null; }
    }
}
