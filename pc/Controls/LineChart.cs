using System.Windows;
using System.Windows.Media;
using Control.Display;

namespace Control.Controls;

/// <summary>Gráfica de línea ligera dibujada con WPF, sin librerías externas.</summary>
public sealed class LineChart : FrameworkElement
{
    public static readonly DependencyProperty ValuesProperty = DependencyProperty.Register(
        nameof(Values), typeof(IReadOnlyList<double?>), typeof(LineChart),
        new FrameworkPropertyMetadata(null, FrameworkPropertyMetadataOptions.AffectsRender));

    public static readonly DependencyProperty MaximumProperty = DependencyProperty.Register(
        nameof(Maximum), typeof(double), typeof(LineChart),
        new FrameworkPropertyMetadata(100d, FrameworkPropertyMetadataOptions.AffectsRender));

    public static readonly DependencyProperty CapacityProperty = DependencyProperty.Register(
        nameof(Capacity), typeof(int), typeof(LineChart),
        new FrameworkPropertyMetadata(0, FrameworkPropertyMetadataOptions.AffectsRender));

    public static readonly DependencyProperty StrokeProperty = DependencyProperty.Register(
        nameof(Stroke), typeof(Brush), typeof(LineChart),
        new FrameworkPropertyMetadata(Brushes.White, FrameworkPropertyMetadataOptions.AffectsRender));

    public static readonly DependencyProperty StrokeThicknessProperty = DependencyProperty.Register(
        nameof(StrokeThickness), typeof(double), typeof(LineChart),
        new FrameworkPropertyMetadata(1.5d, FrameworkPropertyMetadataOptions.AffectsRender));

    public static readonly DependencyProperty FillOpacityProperty = DependencyProperty.Register(
        nameof(FillOpacity), typeof(double), typeof(LineChart),
        new FrameworkPropertyMetadata(0.12d, FrameworkPropertyMetadataOptions.AffectsRender));

    /// <summary>Halo suave bajo la línea (0 = sin halo). Se dibuja con un trazo ancho y transparente: sin efectos de GPU.</summary>
    public static readonly DependencyProperty GlowOpacityProperty = DependencyProperty.Register(
        nameof(GlowOpacity), typeof(double), typeof(LineChart),
        new FrameworkPropertyMetadata(0.22d, FrameworkPropertyMetadataOptions.AffectsRender));

    public static readonly DependencyProperty GridBrushProperty = DependencyProperty.Register(
        nameof(GridBrush), typeof(Brush), typeof(LineChart),
        new FrameworkPropertyMetadata(null, FrameworkPropertyMetadataOptions.AffectsRender));

    public IReadOnlyList<double?>? Values
    {
        get => (IReadOnlyList<double?>?)GetValue(ValuesProperty);
        set => SetValue(ValuesProperty, value);
    }

    public double Maximum
    {
        get => (double)GetValue(MaximumProperty);
        set => SetValue(MaximumProperty, value);
    }

    public int Capacity
    {
        get => (int)GetValue(CapacityProperty);
        set => SetValue(CapacityProperty, value);
    }

    public Brush Stroke
    {
        get => (Brush)GetValue(StrokeProperty);
        set => SetValue(StrokeProperty, value);
    }

    public double StrokeThickness
    {
        get => (double)GetValue(StrokeThicknessProperty);
        set => SetValue(StrokeThicknessProperty, value);
    }

    public double FillOpacity
    {
        get => (double)GetValue(FillOpacityProperty);
        set => SetValue(FillOpacityProperty, value);
    }

    public double GlowOpacity
    {
        get => (double)GetValue(GlowOpacityProperty);
        set => SetValue(GlowOpacityProperty, value);
    }

    /// <summary>Si se indica, dibuja líneas de referencia al 0, 50 y 100 %.</summary>
    public Brush? GridBrush
    {
        get => (Brush?)GetValue(GridBrushProperty);
        set => SetValue(GridBrushProperty, value);
    }

    protected override void OnRender(DrawingContext drawingContext)
    {
        var width = ActualWidth;
        var height = ActualHeight;
        if (width <= 0 || height <= 0)
        {
            return;
        }

        // Fondo transparente para que el área responda al ratón (tooltips).
        drawingContext.DrawRectangle(Brushes.Transparent, null, new Rect(0, 0, width, height));

        if (GridBrush is { } gridBrush)
        {
            var gridPen = new Pen(gridBrush, 1);
            gridPen.Freeze();
            foreach (var fraction in new[] { 0d, 0.5, 1d })
            {
                var y = Math.Round(height * fraction) + 0.5;
                drawingContext.DrawLine(gridPen, new Point(0, y), new Point(width, y));
            }
        }

        var values = Values;
        if (values is null || values.Count == 0)
        {
            return;
        }

        var pen = new Pen(Stroke, StrokeThickness) { LineJoin = PenLineJoin.Round, StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round };
        pen.Freeze();

        Brush? fill = null;
        Pen? glow = null;
        if (Stroke is SolidColorBrush solid)
        {
            if (FillOpacity > 0)
            {
                // Degradado vertical: color arriba, transparente abajo.
                var top = Color.FromArgb((byte)Math.Clamp(FillOpacity * 2.2 * 255, 0, 255), solid.Color.R, solid.Color.G, solid.Color.B);
                var bottom = Color.FromArgb(0, solid.Color.R, solid.Color.G, solid.Color.B);
                fill = new LinearGradientBrush(top, bottom, new Point(0, 0), new Point(0, 1));
                fill.Freeze();
            }

            if (GlowOpacity > 0)
            {
                var glowBrush = new SolidColorBrush(solid.Color) { Opacity = GlowOpacity };
                glowBrush.Freeze();
                glow = new Pen(glowBrush, StrokeThickness + 5) { LineJoin = PenLineJoin.Round, StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round };
                glow.Freeze();
            }
        }

        foreach (var segment in ChartGeometry.Segments(values, width, height, Maximum, Capacity))
        {
            if (segment.Count == 1)
            {
                drawingContext.DrawEllipse(Stroke, null, segment[0], StrokeThickness, StrokeThickness);
                continue;
            }

            if (fill is not null)
            {
                var area = new StreamGeometry();
                using (var context = area.Open())
                {
                    context.BeginFigure(new Point(segment[0].X, height), isFilled: true, isClosed: true);
                    foreach (var point in segment)
                    {
                        context.LineTo(point, isStroked: false, isSmoothJoin: false);
                    }

                    context.LineTo(new Point(segment[^1].X, height), isStroked: false, isSmoothJoin: false);
                }

                area.Freeze();
                drawingContext.DrawGeometry(fill, null, area);
            }

            var line = new StreamGeometry();
            using (var context = line.Open())
            {
                context.BeginFigure(segment[0], isFilled: false, isClosed: false);
                for (var i = 1; i < segment.Count; i++)
                {
                    context.LineTo(segment[i], isStroked: true, isSmoothJoin: true);
                }
            }

            line.Freeze();
            if (glow is not null)
            {
                drawingContext.DrawGeometry(null, glow, line);
            }

            drawingContext.DrawGeometry(null, pen, line);
        }
    }
}
