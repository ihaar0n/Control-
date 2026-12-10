using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;

namespace Control.Display;

/// <summary>
/// Entrada escalonada de los paneles al abrir una página: opacidad y 12 px hacia arriba, curva exponencial,
/// cada panel 45 ms después del anterior (máximo 6 pasos). Solo transform y opacidad.
/// Respeta «Mostrar animaciones en Windows» desactivado.
/// </summary>
public static class Motion
{
    private const double Distance = 12;
    private const int StepMilliseconds = 45;
    private const int MaxSteps = 6;

    public static readonly DependencyProperty RevealProperty = DependencyProperty.RegisterAttached(
        "Reveal", typeof(bool), typeof(Motion), new PropertyMetadata(false, OnRevealChanged));

    private static readonly IEasingFunction Ease = Freeze(new QuarticEase { EasingMode = EasingMode.EaseOut });

    public static bool GetReveal(DependencyObject element) => (bool)element.GetValue(RevealProperty);

    public static void SetReveal(DependencyObject element, bool value) => element.SetValue(RevealProperty, value);

    private static void OnRevealChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is FrameworkElement element)
        {
            element.Loaded -= OnLoaded;
            if (e.NewValue is true)
            {
                element.Loaded += OnLoaded;
            }
        }
    }

    private static void OnLoaded(object sender, RoutedEventArgs e)
    {
        var element = (FrameworkElement)sender;
        if (!SystemParameters.ClientAreaAnimation || !element.IsVisible)
        {
            return;
        }

        var delay = TimeSpan.FromMilliseconds(Math.Min(Position(element), MaxSteps) * StepMilliseconds);
        var translate = element.RenderTransform as TranslateTransform;
        if (translate is null || translate.IsFrozen)
        {
            translate = new TranslateTransform();
            element.RenderTransform = translate;
        }

        var fade = new DoubleAnimation(0, 1, TimeSpan.FromMilliseconds(260)) { BeginTime = delay, EasingFunction = Ease, FillBehavior = FillBehavior.Stop };
        var slide = new DoubleAnimation(Distance, 0, TimeSpan.FromMilliseconds(360)) { BeginTime = delay, EasingFunction = Ease, FillBehavior = FillBehavior.Stop };

        // Hasta que empiece su turno, el panel no se ve (si no, aparecería y luego «saltaría»).
        element.Opacity = 0;
        fade.Completed += (_, _) => element.Opacity = 1;
        element.BeginAnimation(UIElement.OpacityProperty, fade);
        translate.BeginAnimation(TranslateTransform.YProperty, slide);
    }

    /// <summary>Orden entre los hermanos que también se revelan (por eso el escalonado sigue el orden visual).</summary>
    private static int Position(FrameworkElement element)
    {
        if (VisualTreeHelper.GetParent(element) is not Panel parent)
        {
            return 0;
        }

        var index = 0;
        foreach (UIElement child in parent.Children)
        {
            if (ReferenceEquals(child, element))
            {
                return index;
            }

            if (child is FrameworkElement sibling && GetReveal(sibling) && sibling.Visibility == Visibility.Visible)
            {
                index++;
            }
        }

        return index;
    }

    private static T Freeze<T>(T freezable)
        where T : Freezable
    {
        freezable.Freeze();
        return freezable;
    }
}
