# Preserve the pinned Billing SDK even though catalog recognition does not call it.
-keep class com.android.billingclient.** { *; }
