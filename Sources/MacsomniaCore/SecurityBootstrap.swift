import Foundation

public enum SecurityBootstrap {
    public static func quote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// This script is held in the verified running app's memory. Never execute a project script as root.
    public static func script(appPath: String, clientHash: String, helperHash: String, userID: UInt32,
                              enrollment: Enrollment?) throws -> String {
        guard appPath.hasPrefix("/"), !appPath.contains("\n"), HelperConfiguration.isHash(clientHash),
              HelperConfiguration.isHash(helperHash), userID >= 500, userID < UInt32.max - 1 else {
            throw SecurityFailure.rejected("Invalid setup parameters.")
        }
        if let enrollment, !enrollment.valid { throw SecurityFailure.rejected("Invalid enrollment.") }
        let action: String
        if let enrollment {
            let data = try JSONEncoder().encode(enrollment).base64EncodedString()
            action = "--install \"$stagedApp\" \(userID) \(quote(clientHash)) \(quote(data))"
        } else { action = "--uninstall" }
        let clientRequirement = "=identifier \"local.macsomnia.app\" and cdhash H\"\(clientHash)\""
        let helperRequirement = "=identifier \"\(HelperIdentity.label)\" and cdhash H\"\(helperHash)\""
        return """
        set -eu
        umask 077
        # Kernel alarm survives exec. Bound root-side work even if the GUI launcher disappears.
        run_bounded() {
            /usr/bin/perl -e 'my $seconds = shift; alarm $seconds; exec @ARGV; die "exec failed";' "$@"
        }
        # Reject unexpected path ownership, modes, symlinks and ACLs BEFORE copying or executing app code.
        check_directory() {
            [ -d "$1" ] && [ ! -L "$1" ] || exit 70
            [ "$(/usr/bin/stat -f '%u:%Lp' "$1")" = '0:755' ] || exit 71
            [ "$(/bin/ls -lde "$1" | /usr/bin/wc -l | /usr/bin/tr -d ' ')" = '1' ] || exit 72
        }
        check_directory /Library
        check_directory /Library/PrivilegedHelperTools
        check_directory /Library/LaunchDaemons
        if [ ! -e \(quote(HelperIdentity.directory)) ] && [ ! -L \(quote(HelperIdentity.directory)) ]; then
            /bin/mkdir -m 755 \(quote(HelperIdentity.directory))
        fi
        check_directory \(quote(HelperIdentity.directory))
        lock=\(quote(HelperIdentity.directory + "/.setup.lock"))
        /bin/mkdir -m 700 "$lock" || { echo 'Another setup is active or needs administrator recovery.' >&2; exit 74; }
        stage=''
        cleanup() {
            if [ -n "$stage" ]; then /bin/rm -rf -- "$stage"; fi
            /bin/rmdir "$lock"
            \(enrollment == nil ? "/bin/rmdir " + quote(HelperIdentity.directory) + " 2>/dev/null || :" : ":")
        }
        trap cleanup EXIT
        trap 'exit 73' HUP INT TERM
        stage=$(/usr/bin/mktemp -d \(quote(HelperIdentity.directory + "/.stage.XXXXXXXX")))
        /bin/chmod 700 "$stage"
        stagedApp="$stage/Macsomnia.app"
        run_bounded 30 /usr/bin/ditto --noextattr --noacl --norsrc \(quote(appPath)) "$stagedApp"
        run_bounded 15 /usr/sbin/chown -R -P 0:0 "$stagedApp"
        run_bounded 15 /bin/chmod -R go-w "$stagedApp"
        run_bounded 30 /usr/bin/codesign --verify --deep --strict --all-architectures -R \(quote(clientRequirement)) "$stagedApp"
        run_bounded 30 /usr/bin/codesign --verify --strict --all-architectures -R \(quote(helperRequirement)) "$stagedApp/Contents/Library/Helpers/MacsomniaHelper"
        # First execution of app-supplied code as root happens ONLY after protected-copy verification.
        run_bounded 90 "$stagedApp/Contents/Library/Helpers/MacsomniaHelper" \(action)
        """
    }

    public static func appleScript(for script: String) -> String {
        let command = "/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin LANG=C LC_ALL=C /bin/sh -c " + quote(script)
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: "\\r").replacingOccurrences(of: "\n", with: "\\n")
        return "do shell script \"\(escaped)\" with administrator privileges"
    }
}
