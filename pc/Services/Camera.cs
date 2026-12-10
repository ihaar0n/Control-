using Windows.Media.Capture;
using Windows.Media.MediaProperties;
using Windows.Storage.Streams;

namespace Control.Services;

/// <summary>Foto con la webcam del PC (si hay y Windows deja usarla a las apps de escritorio).</summary>
public static class Camera
{
    private static readonly SemaphoreSlim Gate = new(1, 1);

    public static async Task<byte[]?> PhotoAsync()
    {
        await Gate.WaitAsync();
        try
        {
            using var mc = new MediaCapture();
            await mc.InitializeAsync(new MediaCaptureInitializationSettings
            {
                StreamingCaptureMode = StreamingCaptureMode.Video,
                MemoryPreference = MediaCaptureMemoryPreference.Cpu,
            });
            await Task.Delay(800); // que la cámara ajuste la luz
            using var stream = new InMemoryRandomAccessStream();
            await mc.CapturePhotoToStreamAsync(ImageEncodingProperties.CreateJpeg(), stream);
            var size = (uint)stream.Size;
            using var reader = new DataReader(stream.GetInputStreamAt(0));
            await reader.LoadAsync(size);
            var bytes = new byte[size];
            reader.ReadBytes(bytes);
            return bytes;
        }
        catch (Exception ex)
        {
            Core.Log.Add("Webcam no disponible: " + ex.Message, "warn");
            return null;
        }
        finally
        {
            Gate.Release();
        }
    }
}
