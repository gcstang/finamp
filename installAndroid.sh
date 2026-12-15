#!/bin/bash

#export PATH="$HOME/Library/Android/sdk/platform-tools:$PATH"
#   adb -s 192.168.1.116:35907 install -r -g \
#     /Users/gfcollin/dev/AndroidStudioProjects/finamp/build/app/outputs/flutter-apk/app-debug.apk


#fvm flutter config --jdk-dir ~/.sdkman/candidates/java/21.0.5-oracle
#fvm flutter build apk --debug

export PATH="$HOME/Library/Android/sdk/platform-tools:$PATH"
   APK=/Users/gfcollin/dev/AndroidStudioProjects/finamp/build/app/outputs/flutter-apk/app-debug.apk
   PKG=com.unicornsonlsd.finamp.debug

   for d in $(adb devices | sed -n '2,$p' | awk '$2=="device"{print $1}'); do
     ( echo "== installing on $d"; adb -s "$d" install -r -g "$APK" | tail -2
       echo "== launching $PKG on $d"; adb -s "$d" shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 2>/dev/null | tail -1
     ) &
   done
   wait
