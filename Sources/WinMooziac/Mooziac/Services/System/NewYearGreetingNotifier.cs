using System.Diagnostics;
using Windows.Data.Xml.Dom;
using Windows.UI.Notifications;

namespace Mooziac.Services.System;

/// <summary>
/// One-time, fail-silent "Happy New Year 2027!" local toast notification for Windows.
/// Checks local system date/time on launch (Jan 1–7, 2027). Clicking dismisses it and
/// opens Buy Me a Coffee. Never throws if notifications are disabled or unsupported.
/// </summary>
public static class NewYearGreetingNotifier
{
    private const string CoffeeUrl = "https://buymeacoffee.com/shirkeharsh";
    private const string SentinelFileName = "new_year_2027_notif_sent.flag";

    public static void MaybeSend()
    {
        try
        {
            var now = DateTime.Now;
            if (now.Year != 2027 || now.Month != 1 || now.Day < 1 || now.Day > 7)
                return;

            string dir = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "Mooziac");
            string flag = Path.Combine(dir, SentinelFileName);
            if (File.Exists(flag))
                return;

            string xml = $@"
<toast activationType=""protocol"" launch=""{CoffeeUrl}"">
  <visual>
    <binding template=""ToastGeneric"">
      <text>Happy New Year 2027! 🎉</text>
      <text>Wishing you a year full of great music from Mooziac. Click to buy us a coffee!</text>
    </binding>
  </visual>
</toast>";
            var doc = new XmlDocument();
            doc.LoadXml(xml);
            var toast = new ToastNotification(doc);
            toast.Activated += (_, _) =>
            {
                try { Process.Start(new ProcessStartInfo(CoffeeUrl) { UseShellExecute = true }); } catch { }
            };
            ToastNotificationManager.CreateToastNotifier("app.mooziac.windows").Show(toast);

            Directory.CreateDirectory(dir);
            File.WriteAllText(flag, now.ToString("O"));
        }
        catch
        {
            // Fail silently — never crash startup if Windows toast API is unavailable or disabled
        }
    }
}
