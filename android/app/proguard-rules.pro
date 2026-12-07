# R8 rules of the app (#289). Libraries bring their own (kotlinx.serialization, OkHttp, Coil, Media3, Firebase),
# the kit's are in kit/consumer-rules.pro.

# Readable stack traces in the logs: file names and line numbers kept (with build/outputs/mapping/release/mapping.txt).
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile
