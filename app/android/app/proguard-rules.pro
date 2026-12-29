# Der Credential Manager findet diesen Anbieter nur über den Klassennamen.
-if class androidx.credentials.CredentialManager
-keep class androidx.credentials.playservices.** { *; }
