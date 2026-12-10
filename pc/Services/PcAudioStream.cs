using System.Net.WebSockets;
using System.Text;
using System.Threading.Channels;
using Control.Core;
using NAudio.CoreAudioApi;
using NAudio.Wave;

namespace Control.Services;

/// <summary>Manda al móvil lo que suena en el PC (captura «loopback» de Windows), en trozos pequeños para que llegue con poco retraso.</summary>
public static class PcAudioStream
{
    /// <summary>Una muestra como número entre -1 y 1.</summary>
    private static float Sample(byte[] buf, int i, bool isFloat, int bytes)
    {
        if (isFloat) return BitConverter.ToSingle(buf, i);
        return bytes switch
        {
            2 => BitConverter.ToInt16(buf, i) / 32768f,
            3 => ((buf[i] << 8) | (buf[i + 1] << 16) | (buf[i + 2] << 24)) / 2147483648f,
            _ => BitConverter.ToInt32(buf, i) / 2147483648f,
        };
    }

    public static async Task Run(WebSocket ws, CancellationToken token)
    {
        using var cts = CancellationTokenSource.CreateLinkedTokenSource(token);
        WasapiLoopbackCapture? cap = null;
        try
        {
            cap = new WasapiLoopbackCapture();
            var fmt = cap.WaveFormat;
            var inCh = Math.Max(1, fmt.Channels);
            var outCh = Math.Min(2, inCh);
            var isFloat = fmt.Encoding == WaveFormatEncoding.IeeeFloat || (fmt.Encoding == WaveFormatEncoding.Extensible && fmt.BitsPerSample == 32);
            var bytesPerSample = fmt.BitsPerSample / 8;
            var queue = Channel.CreateBounded<byte[]>(new BoundedChannelOptions(40) { FullMode = BoundedChannelFullMode.DropOldest });

            // El móvil no necesita más de 48 kHz: si Windows va a 96/192 kHz se reduce (media de cada grupo de muestras).
            var outRate = fmt.SampleRate;
            if (outRate > 48000 && outRate % 48000 == 0) outRate = 48000;
            else if (outRate > 48000 && outRate % 44100 == 0) outRate = 44100;
            var factor = Math.Max(1, fmt.SampleRate / outRate);

            cap.DataAvailable += (_, e) =>
            {
                if (e.BytesRecorded <= 0) return;
                var frames = e.BytesRecorded / (bytesPerSample * inCh);
                var outFrames = frames / factor;
                var pcm = new byte[outFrames * outCh * 2];
                var o = 0;
                for (var f = 0; f < outFrames; f++)
                {
                    for (var c = 0; c < outCh; c++)
                    {
                        var sum = 0f;
                        for (var k = 0; k < factor; k++)
                            sum += Sample(e.Buffer, ((f * factor + k) * inCh + c) * bytesPerSample, isFloat, bytesPerSample);
                        var v = (short)Math.Clamp((int)(sum / factor * 32767f), short.MinValue, short.MaxValue);
                        pcm[o++] = (byte)v;
                        pcm[o++] = (byte)(v >> 8);
                    }
                }

                queue.Writer.TryWrite(pcm);
            };

            var head = Encoding.UTF8.GetBytes($"{{\"rate\":{outRate},\"ch\":{outCh}}}");
            await ws.SendAsync(head, WebSocketMessageType.Text, true, cts.Token);
            cap.StartRecording();
            Log.Add("Sonido del PC enviándose al móvil", "info");

            // Si el móvil cierra, se para.
            _ = Task.Run(async () =>
            {
                var buf = new byte[256];
                try
                {
                    while (ws.State == WebSocketState.Open)
                    {
                        var r = await ws.ReceiveAsync(buf, cts.Token);
                        if (r.MessageType == WebSocketMessageType.Close) break;
                    }
                }
                catch { }
                finally
                {
                    cts.Cancel();
                }
            });

            while (!cts.IsCancellationRequested && ws.State == WebSocketState.Open)
            {
                var chunk = await queue.Reader.ReadAsync(cts.Token);
                await ws.SendAsync(chunk, WebSocketMessageType.Binary, true, cts.Token);
            }
        }
        catch (OperationCanceledException) { }
        catch (Exception ex)
        {
            Log.Error("Sonido al móvil", ex);
        }
        finally
        {
            try { cap?.StopRecording(); } catch { }
            cap?.Dispose();
            try
            {
                if (ws.State == WebSocketState.Open) await ws.CloseAsync(WebSocketCloseStatus.NormalClosure, "", CancellationToken.None);
            }
            catch { }
        }
    }
}
