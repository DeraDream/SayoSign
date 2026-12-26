# Download center

The Downloads root tab lists queued, active, paused, failed and completed items.
The settings button controls the maximum number of simultaneous URLSession downloads
(1–5) and shows the system notification authorization state. Cancelling an active
or failed task requires confirmation and removes any partial/staged file, not an
already imported app. Removing or clearing completed records also leaves imported
apps untouched. Transient network errors are retried up to three times with increasing
delay, with a countdown and an option to retry now; other errors require manual retry.
Speed and remaining time are estimates and are unavailable when the server does not
report a length or there is not enough recent progress. A background task and its
import stage share one row, linked by task ID rather than display name.

Downloads use a background URLSession and save their manifest and any available
resume data. Resume data can expire or be unavailable; in that case a retry may
restart from the beginning. iOS controls background execution, especially after
force quit; queued retries are best effort, not a guarantee of immediate execution.
Downloaded IPA files are imported through the existing validation and replacement
confirmation flow. Imports waiting for user confirmation require the app to be open.

Completed records are retained (up to 100), without retaining the downloaded IPA
in the download staging directory after successful import. Notifications can be
enabled from the download center; iOS notification settings apply. The app never
requests notification permission solely because a download starts.

The Live Activity is a status display only; it does not keep the app running.
