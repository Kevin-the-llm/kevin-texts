# Rules for the release build's code shrinker (R8).
#
# Secure chat's MLS engine (native/secure_mls) talks to its Rust part
# through JNA. JNA finds Java classes, fields and methods BY NAME from native code.
# The shrinker renames and removes them, because no Java code uses them
# that way. Then the app dies right after a secure chat sign-in
# ("Can't obtain peer field ID for class com.sun.jna.Pointer").
-dontwarn java.awt.**
-dontwarn com.sun.jna.**
-keep class com.sun.jna.** { *; }
-keep class * implements com.sun.jna.** { *; }
-keepclassmembers class * extends com.sun.jna.** { public *; }

# The engine's generated bindings: records and errors go through JNA too.
-keep class uniffi.** { *; }
