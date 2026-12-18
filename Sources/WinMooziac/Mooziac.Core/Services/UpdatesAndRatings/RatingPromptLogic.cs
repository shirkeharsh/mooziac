using Mooziac.Core.Settings;

namespace Mooziac.Core.Services.UpdatesAndRatings;

/// <summary>
/// Manages rating/support prompt eligibility, 3-day / 14-day snooze, and song completion counters.
/// Mirrors RatingPromptManager.swift.
/// </summary>
public sealed class RatingPromptLogic
{
    private readonly SettingsService _settings;

    public RatingPromptLogic(SettingsService? settings = null)
    {
        _settings = settings ?? SettingsService.Shared;
    }

    public bool HasInteracted
    {
        get => _settings.Read(d => d.RatingHasInteracted);
        set => _settings.Update(d => d.RatingHasInteracted = value);
    }

    public int PromptShownCount
    {
        get => _settings.Read(d => d.RatingPromptShownCount);
        set => _settings.Update(d => d.RatingPromptShownCount = value);
    }

    public double LastPromptDateUnix
    {
        get => _settings.Read(d => d.RatingLastPromptDate);
        set => _settings.Update(d => d.RatingLastPromptDate = value);
    }

    public int LaunchCount => _settings.Read(d => d.RatingLaunchCount);
    public int SongsCompletedCount => _settings.Read(d => d.RatingSongsCompletedCount);

    public bool IsEligibleForPrompt
    {
        get
        {
            if (HasInteracted) return false;
            if (PromptShownCount >= 3) return false;

            double now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            double lastPrompt = LastPromptDateUnix;
            if (lastPrompt > 0 && (now - lastPrompt) < 14 * 86400)
                return false;

            double firstLaunch = _settings.Read(d => d.RatingFirstLaunchDate);
            if (firstLaunch <= 0) return false;
            return (now - firstLaunch) >= 3 * 86400 && (LaunchCount >= 5 || SongsCompletedCount >= 20);
        }
    }

    public void RecordLaunch()
    {
        double now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        _settings.Update(d =>
        {
            if (d.RatingFirstLaunchDate <= 0) d.RatingFirstLaunchDate = now;
            d.RatingLaunchCount++;
        });
    }

    public void RecordSongCompleted() =>
        _settings.Update(d => d.RatingSongsCompletedCount++);

    public void Snooze()
    {
        double now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        _settings.Update(d =>
        {
            d.RatingLastPromptDate = now;
            d.RatingPromptShownCount++;
        });
    }

    public void MarkInteracted() =>
        _settings.Update(d => d.RatingHasInteracted = true);

    public bool ShouldShowPrompt() => IsEligibleForPrompt;
}
