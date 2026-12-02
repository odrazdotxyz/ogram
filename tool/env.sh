# Sourced by the scripts in tool/: the toolchain of this machine, which is not on
# the user's PATH. Override any of these by setting them before sourcing.
export FLUTTER_ROOT="${FLUTTER_ROOT:-$HOME/dev/flutter}"
export JAVA_HOME="${JAVA_HOME:-$HOME/dev/jdk/jdk-17.0.21.1+2}"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Android/Sdk}"
export PATH="$FLUTTER_ROOT/bin:$JAVA_HOME/bin:$ANDROID_HOME/platform-tools:$PATH"
