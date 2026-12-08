# Next lab build: agreed with Dinis, 8 December 2026, after 0.1.150 and 0.1.151

1. Keep the last run's log on disk as it is written (POC 2 and POC 9), so it survives the app being closed and can always be sent from POC 8 (Dinis: "good idea to keep the last log intact").
2. M-Lab (ndt7) test in POC 9: off by default, run only when the person presses it, with the note that M-Lab stores and publishes the IP address and the results (Dinis's yes, 19:55 UTC). Locate v2 (`/v2/nearest/ndt/ndt7`, results[0].urls), WebSocket subprotocol `net.measurementlab.ndt.v7`, about 10 s down and 10 s up.
3. Scrolling dismisses the keyboard (POC 2, POC 8).
4. The lab row on the home screen: a line under it, and a word in the section's footer; a drawing when a design agent exists.
