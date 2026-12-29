# Der Credential Manager findet diesen Anbieter nur über den Klassennamen.
-if class androidx.credentials.CredentialManager
-keep class androidx.credentials.playservices.** { *; }

# Room lädt die Datenbank des WorkManagers per Reflection. Die Regel von Room
# hält nur die Klasse, nicht den Konstruktor; ohne ihn stürzt die App beim Start
# ab („Failed to create an instance of class androidx.work.impl.WorkDatabase“).
-keep class * extends androidx.room.RoomDatabase { <init>(); }

# WorkManager erzeugt Worker über den Klassennamen (BackgroundSyncWorker).
-keep class * extends androidx.work.ListenableWorker {
    public <init>(android.content.Context, androidx.work.WorkerParameters);
}
