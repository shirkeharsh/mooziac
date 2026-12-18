using Mooziac.Core.Services.Audio;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;

namespace Mooziac.Services.Audio;

/// <summary>
/// Validates local audio file drops for WinUI 3 drag-and-drop.
/// Mirrors AudioDropValidator.swift.
/// </summary>
public static class AudioDropValidator
{
    public static bool IsSupportedAudioPath(string? path) =>
        AudioDropValidatorCore.IsSupportedAudioFile(path);

    public static async Task<List<string>> ExtractAudioPathsAsync(DataPackageView dataView)
    {
        var results = new List<string>();
        if (!dataView.Contains(StandardDataFormats.StorageItems))
            return results;

        try
        {
            var items = await dataView.GetStorageItemsAsync();
            foreach (var item in items)
            {
                if (item is StorageFile file && IsSupportedAudioPath(file.Path))
                    results.Add(file.Path);
            }
        }
        catch
        {
            // Ignore transient clipboard/drag failures
        }
        return results;
    }
}
