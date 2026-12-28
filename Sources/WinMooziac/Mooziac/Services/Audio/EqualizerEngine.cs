using System.Globalization;
using System.Text.RegularExpressions;
using Mooziac.Core.Settings;
using NAudio.Wave;

namespace Mooziac.Services.Audio;

/// <summary>
/// Studio-grade double-precision 10-band Graphic + Parametric/AutoEQ Equalizer
/// mirroring macOS EqualizerEngine.swift (Robert Bristow-Johnson Audio EQ Cookbook).
/// - Low-shelf (31 Hz) + Peaking (62 Hz - 8 kHz) + High-shelf (16 kHz)
/// - Nyquist guard (f0 >= sr * 0.45 bypass) so high bands never ring/alias
/// - Transparent soft-knee limiter at -0.3 dBFS
/// - EqualizerAPO / AutoEQ ParametricEQ.txt import
/// </summary>
public sealed class EqualizerEngine
{
    public static EqualizerEngine Shared { get; } = new();

    public const int BandCount = 10;
    public const float MaxDb = 12.0f;
    public static readonly float[] Frequencies = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];
    public static readonly string[] Labels = ["31", "62", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"];

    public enum FilterType
    {
        Peaking,
        LowShelf,
        HighShelf,
        LowPass,
        HighPass
    }

    public sealed record ParametricFilter(FilterType Type, float Frequency, float GainDb, float Q);
    public sealed record Preset(string Name, float[] Gains);

    public static readonly IReadOnlyList<Preset> Presets =
    [
        new("Flat",         [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        new("Bass boost",   [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
        new("Treble boost", [0, 0, 0, 0, 0, 0, 2, 4, 5, 6]),
        new("Vocal",        [-2, -2, -1, 1, 3, 4, 3, 1, 0, -1]),
        new("Rock",         [5, 4, 2, -1, -2, -1, 2, 4, 5, 5]),
        new("Pop",          [-1, 1, 3, 4, 3, 0, -1, -1, 1, 2]),
        new("Jazz",         [3, 2, 0, 2, -2, -2, 0, 2, 3, 4]),
        new("Classical",    [4, 3, 2, 1, -1, -1, 0, 2, 3, 4]),
        new("Dance",        [6, 5, 3, 0, 0, -2, -3, -3, 0, 0]),
        new("Electronic",   [5, 4, 1, 0, -2, 2, 1, 1, 4, 5]),
        new("Hip-hop",      [5, 4, 1, 3, -1, -1, 1, -1, 2, 3]),
        new("Acoustic",     [4, 4, 3, 1, 2, 2, 3, 3, 3, 2])
    ];

    private readonly object _lock = new();
    private bool _enabled;
    private float _preampDb;
    private bool _autoHeadroom = true;
    private float[] _gains = new float[BandCount];
    private string _activePresetName = "Flat";
    private List<ParametricFilter> _parametricFilters = [];
    private int _revision;

    public event Action? Changed;

    private EqualizerEngine()
    {
        var s = SettingsService.Shared;
        _enabled = s.Read(d => d.EqualizerEnabled);
        _preampDb = Math.Clamp(s.Read(d => d.EqualizerPreampDb), -12f, 12f);
        _autoHeadroom = s.Read(d => d.EqualizerAutoHeadroom);
        _activePresetName = s.Read(d => d.EqualizerActivePreset) ?? "Flat";
        var savedGains = s.Read(d => d.EqualizerGains);
        if (savedGains is { Length: BandCount })
        {
            for (int i = 0; i < BandCount; i++)
                _gains[i] = Math.Clamp(savedGains[i], -MaxDb, MaxDb);
        }
    }

    public bool IsEnabled
    {
        get { lock (_lock) return _enabled; }
        set
        {
            lock (_lock) { _enabled = value; _revision++; }
            SettingsService.Shared.Update(d => d.EqualizerEnabled = value, "equalizerEnabled");
            Changed?.Invoke();
        }
    }

    public float PreampDb
    {
        get { lock (_lock) return _preampDb; }
        set
        {
            float v = Math.Clamp(value, -12f, 12f);
            lock (_lock) { _preampDb = v; _revision++; }
            SettingsService.Shared.Update(d => d.EqualizerPreampDb = v, "equalizerPreampDb");
            Changed?.Invoke();
        }
    }

    public bool AutoHeadroom
    {
        get { lock (_lock) return _autoHeadroom; }
        set
        {
            lock (_lock) { _autoHeadroom = value; _revision++; }
            SettingsService.Shared.Update(d => d.EqualizerAutoHeadroom = value, "equalizerAutoHeadroom");
            Changed?.Invoke();
        }
    }

    public string ActivePresetName
    {
        get { lock (_lock) return _activePresetName; }
    }

    public float[] GetGains()
    {
        lock (_lock) return (float[])_gains.Clone();
    }

    public void SetBandGain(int index, float gainDb)
    {
        if (index < 0 || index >= BandCount) return;
        float clamped = Math.Clamp(gainDb, -MaxDb, MaxDb);
        float[] copy;
        lock (_lock)
        {
            _gains[index] = clamped;
            _activePresetName = "Custom";
            _parametricFilters.Clear();
            _revision++;
            copy = (float[])_gains.Clone();
        }
        SettingsService.Shared.Update(d =>
        {
            d.EqualizerGains = copy;
            d.EqualizerActivePreset = "Custom";
        }, "equalizerGains");
        Changed?.Invoke();
    }

    public void ApplyPreset(string name)
    {
        var preset = Presets.FirstOrDefault(p => p.Name.Equals(name, StringComparison.OrdinalIgnoreCase));
        if (preset is null) return;
        float[] copy = (float[])preset.Gains.Clone();
        lock (_lock)
        {
            _gains = (float[])copy.Clone();
            _activePresetName = preset.Name;
            _parametricFilters.Clear();
            _revision++;
        }
        SettingsService.Shared.Update(d =>
        {
            d.EqualizerGains = copy;
            d.EqualizerActivePreset = preset.Name;
        }, "equalizerActivePreset");
        Changed?.Invoke();
    }

    public void Reset() => ApplyPreset("Flat");

    /// <summary>Parses EqualizerAPO / AutoEQ ParametricEQ.txt lines and activates them.</summary>
    public int ImportParametricEqText(string text)
    {
        if (string.IsNullOrWhiteSpace(text)) return 0;
        var parsed = new List<ParametricFilter>();
        float preamp = 0f;

        var rxPreamp = new Regex(@"^Preamp:\s*([+-]?\d+(?:\.\d+)?)\s*dB", RegexOptions.IgnoreCase);
        var rxFilter = new Regex(@"^Filter\s+\d+:\s*ON\s+(PK|LSC|HSC|LS|HS|LP|HP)\s+Fc\s+(\d+(?:\.\d+)?)\s*Hz\s+Gain\s+([+-]?\d+(?:\.\d+)?)\s*dB(?:\s+Q\s+(\d+(?:\.\d+)?))?", RegexOptions.IgnoreCase);

        foreach (string rawLine in text.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries))
        {
            string line = rawLine.Trim();
            var pm = rxPreamp.Match(line);
            if (pm.Success && float.TryParse(pm.Groups[1].Value, NumberStyles.Float, CultureInfo.InvariantCulture, out float pd))
            {
                preamp = Math.Clamp(pd, -12f, 12f);
                continue;
            }
            var fm = rxFilter.Match(line);
            if (!fm.Success) continue;

            var ft = fm.Groups[1].Value.ToUpperInvariant() switch
            {
                "LSC" or "LS" => FilterType.LowShelf,
                "HSC" or "HS" => FilterType.HighShelf,
                "LP" => FilterType.LowPass,
                "HP" => FilterType.HighPass,
                _ => FilterType.Peaking
            };
            float fc = float.Parse(fm.Groups[2].Value, CultureInfo.InvariantCulture);
            float gain = float.Parse(fm.Groups[3].Value, CultureInfo.InvariantCulture);
            float q = fm.Groups[4].Success ? float.Parse(fm.Groups[4].Value, CultureInfo.InvariantCulture) : 1.0f;
            parsed.Add(new ParametricFilter(ft, Math.Clamp(fc, 10, 24000), Math.Clamp(gain, -24, 24), Math.Clamp(q, 0.1f, 18f)));
        }

        if (parsed.Count == 0) return 0;
        lock (_lock)
        {
            _parametricFilters = parsed;
            _preampDb = preamp;
            _activePresetName = "AutoEQ";
            _enabled = true;
            _revision++;
        }
        SettingsService.Shared.Update(d =>
        {
            d.EqualizerEnabled = true;
            d.EqualizerPreampDb = preamp;
            d.EqualizerActivePreset = "AutoEQ";
        }, "equalizerActivePreset");
        Changed?.Invoke();
        return parsed.Count;
    }

    public ISampleProvider Wrap(ISampleProvider source) => new EqualizerSampleProvider(source, this);

    internal (bool Enabled, int Revision, double PreampLinear, List<ParametricFilter> Filters) SnapshotConfig()
    {
        lock (_lock)
        {
            if (!_enabled) return (false, _revision, 1.0, []);

            List<ParametricFilter> filters;
            if (_parametricFilters.Count > 0)
            {
                filters = [.. _parametricFilters];
            }
            else
            {
                filters = new List<ParametricFilter>(BandCount);
                for (int i = 0; i < BandCount; i++)
                {
                    if (Math.Abs(_gains[i]) < 0.05f) continue;
                    var type = i == 0 ? FilterType.LowShelf : (i == BandCount - 1 ? FilterType.HighShelf : FilterType.Peaking);
                    float q = i == 0 || i == BandCount - 1 ? 0.707f : 1.41f;
                    filters.Add(new ParametricFilter(type, Frequencies[i], _gains[i], q));
                }
            }

            float maxBoost = filters.Count > 0 ? Math.Max(0f, filters.Max(f => f.GainDb)) : 0f;
            float headroomDb = _autoHeadroom ? -Math.Min(maxBoost * 0.5f, 6f) : 0f;
            double preampLinear = Math.Pow(10.0, (_preampDb + headroomDb) / 20.0);
            return (true, _revision, preampLinear, filters);
        }
    }

    private sealed class BiquadD
    {
        private readonly double _b0, _b1, _b2, _a1, _a2;
        private readonly double[] _z1;
        private readonly double[] _z2;

        public BiquadD(int channels, double b0, double b1, double b2, double a0, double a1, double a2)
        {
            double invA0 = Math.Abs(a0) > 1e-12 ? 1.0 / a0 : 1.0;
            _b0 = b0 * invA0;
            _b1 = b1 * invA0;
            _b2 = b2 * invA0;
            _a1 = a1 * invA0;
            _a2 = a2 * invA0;
            _z1 = new double[channels];
            _z2 = new double[channels];
        }

        public double Process(int ch, double x)
        {
            double y = _b0 * x + _z1[ch];
            _z1[ch] = _b1 * x - _a1 * y + _z2[ch];
            _z2[ch] = _b2 * x - _a2 * y;
            return y;
        }

        public static BiquadD? Create(FilterType type, double sampleRate, double freq, double gainDb, double q, int channels)
        {
            // Nyquist guard prevents ringing/aliasing at high frequencies.
            if (sampleRate <= 0 || freq <= 0 || freq >= sampleRate * 0.45) return null;

            double w0 = 2.0 * Math.PI * freq / sampleRate;
            double cosW0 = Math.Cos(w0);
            double sinW0 = Math.Sin(w0);
            double A = Math.Pow(10.0, gainDb / 40.0);
            double alpha = sinW0 / (2.0 * Math.Max(0.1, q));

            double b0, b1, b2, a0, a1, a2;
            switch (type)
            {
                case FilterType.LowShelf:
                {
                    double twoSqrtAAlpha = 2.0 * Math.Sqrt(A) * alpha;
                    b0 = A * ((A + 1) - (A - 1) * cosW0 + twoSqrtAAlpha);
                    b1 = 2 * A * ((A - 1) - (A + 1) * cosW0);
                    b2 = A * ((A + 1) - (A - 1) * cosW0 - twoSqrtAAlpha);
                    a0 = (A + 1) + (A - 1) * cosW0 + twoSqrtAAlpha;
                    a1 = -2 * ((A - 1) + (A + 1) * cosW0);
                    a2 = (A + 1) + (A - 1) * cosW0 - twoSqrtAAlpha;
                    break;
                }
                case FilterType.HighShelf:
                {
                    double twoSqrtAAlpha = 2.0 * Math.Sqrt(A) * alpha;
                    b0 = A * ((A + 1) + (A - 1) * cosW0 + twoSqrtAAlpha);
                    b1 = -2 * A * ((A - 1) + (A + 1) * cosW0);
                    b2 = A * ((A + 1) + (A - 1) * cosW0 - twoSqrtAAlpha);
                    a0 = (A + 1) - (A - 1) * cosW0 + twoSqrtAAlpha;
                    a1 = 2 * ((A - 1) - (A + 1) * cosW0);
                    a2 = (A + 1) - (A - 1) * cosW0 - twoSqrtAAlpha;
                    break;
                }
                case FilterType.LowPass:
                    b0 = (1 - cosW0) / 2.0;
                    b1 = 1 - cosW0;
                    b2 = (1 - cosW0) / 2.0;
                    a0 = 1 + alpha;
                    a1 = -2 * cosW0;
                    a2 = 1 - alpha;
                    break;
                case FilterType.HighPass:
                    b0 = (1 + cosW0) / 2.0;
                    b1 = -(1 + cosW0);
                    b2 = (1 + cosW0) / 2.0;
                    a0 = 1 + alpha;
                    a1 = -2 * cosW0;
                    a2 = 1 - alpha;
                    break;
                default: // Peaking
                    b0 = 1 + alpha * A;
                    b1 = -2 * cosW0;
                    b2 = 1 - alpha * A;
                    a0 = 1 + alpha / A;
                    a1 = -2 * cosW0;
                    a2 = 1 - alpha / A;
                    break;
            }
            return new BiquadD(channels, b0, b1, b2, a0, a1, a2);
        }
    }

    private sealed class EqualizerSampleProvider : ISampleProvider
    {
        private readonly ISampleProvider _source;
        private readonly EqualizerEngine _engine;
        private int _loadedRevision = -1;
        private bool _enabled;
        private double _preampLinear = 1.0;
        private BiquadD[] _stages = [];

        public WaveFormat WaveFormat => _source.WaveFormat;

        public EqualizerSampleProvider(ISampleProvider source, EqualizerEngine engine)
        {
            _source = source;
            _engine = engine;
        }

        public int Read(float[] buffer, int offset, int count)
        {
            int read = _source.Read(buffer, offset, count);
            if (read <= 0) return read;

            var cfg = _engine.SnapshotConfig();
            if (cfg.Revision != _loadedRevision)
            {
                _loadedRevision = cfg.Revision;
                _enabled = cfg.Enabled;
                _preampLinear = cfg.PreampLinear;
                int ch = Math.Max(1, WaveFormat.Channels);
                double sr = WaveFormat.SampleRate;
                _stages = cfg.Enabled
                    ? cfg.Filters
                        .Select(f => BiquadD.Create(f.Type, sr, f.Frequency, f.GainDb, f.Q, ch))
                        .Where(b => b is not null)
                        .Cast<BiquadD>()
                        .ToArray()
                    : [];
            }

            if (!_enabled || (_stages.Length == 0 && Math.Abs(_preampLinear - 1.0) < 0.001))
                return read;

            int channels = Math.Max(1, WaveFormat.Channels);
            const double ceiling = 0.966; // -0.3 dBFS soft-knee limiter
            for (int i = 0; i < read; i++)
            {
                int ch = i % channels;
                double s = buffer[offset + i] * _preampLinear;
                for (int b = 0; b < _stages.Length; b++)
                    s = _stages[b].Process(ch, s);

                if (double.IsNaN(s) || double.IsInfinity(s))
                    s = 0.0;
                else if (Math.Abs(s) > ceiling)
                    s = Math.Sign(s) * (ceiling + (1.0 - ceiling) * Math.Tanh((Math.Abs(s) - ceiling) / (1.0 - ceiling)));

                buffer[offset + i] = (float)s;
            }
            return read;
        }
    }
}
