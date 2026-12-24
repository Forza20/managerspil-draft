# managerspil-draft

Live snake draft til et managerspil. Siden ligger på GitHub Pages, og valgene gemmes i en database i Supabase.

- `index.html`: siden. Hver deltager åbner den med sit personlige link. Uden link kører den som prøveversion i browseren.
- `motor.js`: draftens regler. `node test_motor.js` tester dem.
- `database.sql`: tabeller og funktioner. Serveren håndhæver de samme regler som siden.
- `hent_spillere.py`: henter spillerlisten til `data/spillere.json`.

Personlige links må aldrig lægges i dette repo, for de giver adgang til at vælge.
