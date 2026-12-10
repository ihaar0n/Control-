using System.Windows;

namespace Control.Display;

/// <summary>Convierte una serie en tramos de puntos para dibujar. Un null corta la línea: no se inventan datos.</summary>
public static class ChartGeometry
{
    /// <param name="capacity">
    /// Si es mayor que 0, la escala horizontal es fija para ese número de puntos y la serie se alinea a la derecha
    /// (gráficas en directo). Si es 0, la serie ocupa todo el ancho.
    /// </param>
    public static IReadOnlyList<IReadOnlyList<Point>> Segments(
        IReadOnlyList<double?> values,
        double width,
        double height,
        double maximum,
        int capacity = 0)
    {
        ArgumentNullException.ThrowIfNull(values);
        var segments = new List<IReadOnlyList<Point>>();
        if (values.Count == 0 || width <= 0 || height <= 0 || maximum <= 0)
        {
            return segments;
        }

        var slots = capacity > 0 ? Math.Max(capacity, values.Count) : values.Count;
        var step = slots > 1 ? width / (slots - 1) : 0;
        var offset = slots - values.Count;
        List<Point>? current = null;

        for (var i = 0; i < values.Count; i++)
        {
            if (values[i] is not { } value || double.IsNaN(value))
            {
                current = null;
                continue;
            }

            var x = slots > 1 ? (offset + i) * step : width;
            var y = height - (Math.Clamp(value / maximum, 0, 1) * height);
            if (current is null)
            {
                current = new List<Point>();
                segments.Add(current);
            }

            current.Add(new Point(x, y));
        }

        return segments;
    }
}
