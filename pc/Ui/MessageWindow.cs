using System.Media;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;

namespace Control.Ui;

/// <summary>Mensaje grande en la pantalla del PC, mandado desde el móvil, con respuesta opcional.</summary>
public sealed class MessageWindow : Window
{
    private readonly Action<string>? _reply;
    private readonly System.Windows.Threading.DispatcherTimer? _timer;

    public MessageWindow(string text, string from, int seconds, bool allowReply, Action<string>? reply)
    {
        _reply = reply;
        WindowStyle = WindowStyle.None;
        AllowsTransparency = true;
        ResizeMode = ResizeMode.NoResize;
        Topmost = true;
        ShowInTaskbar = false;
        WindowState = WindowState.Maximized;
        Background = new SolidColorBrush(Color.FromArgb(0xB8, 0x02, 0x03, 0x08));
        FontFamily = (FontFamily)Application.Current.FindResource("TextFont");
        Title = "Mensaje desde el móvil";

        var title = new TextBlock
        {
            Text = text,
            FontFamily = (FontFamily)Application.Current.FindResource("DisplayFont"),
            FontSize = text.Length > 80 ? 34 : text.Length > 30 ? 46 : 64,
            FontWeight = FontWeights.Bold,
            Foreground = Brushes.White,
            TextWrapping = TextWrapping.Wrap,
            TextAlignment = TextAlignment.Center,
            Margin = new Thickness(0, 14, 0, 0),
        };
        var caption = new TextBlock
        {
            Text = $"📱 {from} · {DateTime.Now:HH:mm}",
            FontSize = 15,
            Foreground = new SolidColorBrush(Color.FromRgb(0x78, 0xAF, 0xFF)),
            HorizontalAlignment = HorizontalAlignment.Center,
        };

        var stack = new StackPanel { Width = 760 };
        stack.Children.Add(caption);
        stack.Children.Add(title);

        TextBox? box = null;
        if (allowReply)
        {
            box = new TextBox
            {
                Style = (Style)Application.Current.FindResource("SearchBox"),
                Tag = "Escribe una respuesta y pulsa Intro…",
                Margin = new Thickness(0, 30, 0, 0),
                FontSize = 16,
            };
            box.KeyDown += (_, e) =>
            {
                if (e.Key == Key.Enter) SendReply(box.Text);
            };
            stack.Children.Add(box);
        }

        var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 22, 0, 0) };
        if (allowReply)
        {
            var send = new Button { Content = "Responder", Style = (Style)Application.Current.FindResource("PrimaryButton"), Margin = new Thickness(0, 0, 10, 0) };
            send.Click += (_, _) => SendReply(box!.Text);
            buttons.Children.Add(send);
        }

        var ok = new Button { Content = "Entendido", Style = (Style)Application.Current.FindResource(allowReply ? "GhostButton" : "PrimaryButton") };
        ok.Click += (_, _) => Close();
        buttons.Children.Add(ok);
        stack.Children.Add(buttons);

        var card = new Border
        {
            CornerRadius = new CornerRadius(26),
            Padding = new Thickness(44, 36, 44, 34),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            Background = new LinearGradientBrush(Color.FromRgb(0x10, 0x1A, 0x38), Color.FromRgb(0x2A, 0x10, 0x1A), 45),
            BorderBrush = new LinearGradientBrush(Color.FromRgb(0x2F, 0x7B, 0xFF), Color.FromRgb(0xFF, 0x3B, 0x4E), 45),
            BorderThickness = new Thickness(2),
            Effect = new DropShadowEffect { Color = Color.FromRgb(0x2F, 0x7B, 0xFF), BlurRadius = 70, ShadowDepth = 0, Opacity = 0.6 },
            Child = stack,
            RenderTransformOrigin = new Point(0.5, 0.5),
            RenderTransform = new ScaleTransform(0.92, 0.92),
            Opacity = 0,
        };
        Content = card;

        Loaded += (_, _) =>
        {
            var ease = new QuarticEase { EasingMode = EasingMode.EaseOut };
            card.BeginAnimation(OpacityProperty, new DoubleAnimation(1, TimeSpan.FromMilliseconds(320)) { EasingFunction = ease });
            var st = (ScaleTransform)card.RenderTransform;
            st.BeginAnimation(ScaleTransform.ScaleXProperty, new DoubleAnimation(1, TimeSpan.FromMilliseconds(420)) { EasingFunction = ease });
            st.BeginAnimation(ScaleTransform.ScaleYProperty, new DoubleAnimation(1, TimeSpan.FromMilliseconds(420)) { EasingFunction = ease });
            Activate();
            box?.Focus();
        };
        KeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape) Close();
        };

        if (seconds > 0)
        {
            _timer = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromSeconds(seconds) };
            _timer.Tick += (_, _) => Close();
            _timer.Start();
        }

        Closed += (_, _) => _timer?.Stop();
    }

    private void SendReply(string text)
    {
        if (string.IsNullOrWhiteSpace(text)) return;
        _reply?.Invoke(text.Trim());
        Close();
    }

    private static SoundPlayer? _player;

    public static void PlaySound(bool alarm)
    {
        try
        {
            var media = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "Media");
            var file = alarm ? Path.Combine(media, "Alarm01.wav") : Path.Combine(media, "Windows Notify System Generic.wav");
            if (File.Exists(file))
            {
                _player = new SoundPlayer(file); // se guarda para que no se corte al liberarse
                _player.Play();
            }
            else
            {
                SystemSounds.Exclamation.Play();
            }
        }
        catch { }
    }
}
