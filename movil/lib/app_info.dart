/// Datos de la app.
class AppInfo {
  static const version = '1.7.0';

  /// Servidor de reportes (función «report» en Supabase). Es la clave pública (anon): solo deja
  /// llamar a la función, que tiene límites anti-spam. No da acceso a nada de nadie.
  static const reportUrl = 'https://cdqfwqfpfoothbfbtblp.supabase.co';
  static const reportKey = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImNkcWZ3cWZwZm9vdGhiZmJ0YmxwIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTYxMzkyMzcsImV4cCI6MjExMTcxNTIzN30.9c0m5wQBnUi7lggfuPFDlehDqPoXDfd15MrqBqXgEhc';

  static const github = 'https://github.com/ihaar0n/Control-';
}
