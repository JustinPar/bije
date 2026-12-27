# R8 rules of the kit, applied when the app is minified (#289).

# DTOs are decoded with kotlinx.serialization. Its library rules keep the generated serializers; these keep the
# annotations it reads and the serializable classes' companions, as its README asks for R8 full mode.
-keepattributes RuntimeVisibleAnnotations,AnnotationDefault,InnerClasses,Signature
-if @kotlinx.serialization.Serializable class **
-keepclassmembers class <1> {
    static <1>$Companion Companion;
}
-if @kotlinx.serialization.Serializable class ** {
    static **$* *;
}
-keepclassmembers class <2>$<3> {
    kotlinx.serialization.KSerializer serializer(...);
}
-if @kotlinx.serialization.Serializable class ** {
    public static ** INSTANCE;
}
-keepclassmembers class <1> {
    public static <1> INSTANCE;
    kotlinx.serialization.KSerializer serializer(...);
}

# The emoji list (EmojiComposer) is read from the kit's Java resources: emoji.json stays in the APK by default.

# Bouncy Castle (push relay, #13): only its lightweight primitives are used; the provider classes it ships refer to
# JDK APIs Android lacks.
-dontwarn org.bouncycastle.**
