# iOS — menu Partager

Les fichiers `ios/Share Extension/` et `Runner.entitlements` sont prêts. Il reste à **ajouter la cible dans Xcode** (une fois) :

1. Ouvrir `ios/Runner.xcworkspace` dans Xcode.
2. **File → New → Target → Share Extension** (nom : `Share Extension`).
3. Remplacer le `ShareViewController.swift` généré par celui du dossier `ios/Share Extension/`.
4. Remplacer `Info.plist` de l’extension par celui du dépôt (activation **texte + URL** uniquement).
5. **Signing & Capabilities** sur **Runner** et **Share Extension** :
   - App Groups : `group.com.vortex.app.vortex`
   - User-Defined Setting `CUSTOM_GROUP_ID` = `group.com.vortex.app.vortex` (les deux cibles).
6. Share Extension → **Frameworks** : ajouter la librairie `receive_sharing_intent` (Swift Package).
7. **Build Phases** (Runner) : placer `Embed Foundation Extensions` au-dessus de `Thin Binary`.

```bash
flutter config --enable-swift-package-manager
flutter pub get
```

Sans cette étape Xcode, le partage fonctionne sur **Android** mais pas encore dans la feuille iOS.