using Mooziac.Core.Services;
using Xunit;

namespace Mooziac.Tests;

public class DownloadQueuePersistenceTests : IDisposable
{
    private readonly string _tempDir;

    public DownloadQueuePersistenceTests()
    {
        _tempDir = Path.Combine(Path.GetTempPath(), "mooziac_dl_test_" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(_tempDir);
        DownloadQueuePersistence.CustomFilePath = Path.Combine(_tempDir, "pending_downloads.json");
        DownloadQueuePersistence.Clear();
    }

    public void Dispose()
    {
        DownloadQueuePersistence.Clear();
        DownloadQueuePersistence.CustomFilePath = null;
        if (Directory.Exists(_tempDir)) Directory.Delete(_tempDir, recursive: true);
    }

    [Fact]
    public void SaveAndLoadQueue_PreservesAllJobs()
    {
        var job1 = new PersistedDownloadJob("task_1", "vid_1234567", "Test Song 1", "Test Artist 1", "https://example.com/art1.jpg", DateTimeOffset.UtcNow);
        var job2 = new PersistedDownloadJob("task_2", "vid_7654321", "Test Song 2", "Test Artist 2", "https://example.com/art2.jpg", DateTimeOffset.UtcNow);

        DownloadQueuePersistence.Save([job1, job2]);
        var loaded = DownloadQueuePersistence.Load();

        Assert.Equal(2, loaded.Count);
        Assert.Equal("task_1", loaded[0].TaskId);
        Assert.Equal("Test Song 1", loaded[0].Title);
        Assert.Equal("task_2", loaded[1].TaskId);
        Assert.Equal("vid_7654321", loaded[1].YtVideoId);
    }

    [Fact]
    public void ClearQueue_RemovesPersistedFile()
    {
        var job = new PersistedDownloadJob("task_clear", "vid_clear", "Clear Song", "Clear Artist", "", DateTimeOffset.UtcNow);
        DownloadQueuePersistence.Save([job]);
        Assert.Single(DownloadQueuePersistence.Load());

        DownloadQueuePersistence.Clear();
        Assert.Empty(DownloadQueuePersistence.Load());
    }
}
