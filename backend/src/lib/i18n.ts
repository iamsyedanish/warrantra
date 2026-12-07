/**
 * Text the server sends to people directly (push notifications and emails), in
 * English, French and German. Everything else reaches people through the app,
 * which translates it there.
 */
export type Lang = 'en' | 'fr' | 'de';

/** A profile's locale, or an Accept-Language header, as one of our languages. */
export function langOf(value: string | null | undefined): Lang {
  const v = (value ?? '').toLowerCase();
  for (const part of v.split(',')) {
    const code = part.trim().slice(0, 2);
    if (code === 'fr' || code === 'de' || code === 'en') return code;
  }
  return 'en';
}

type Entry = Record<Lang, string>;

const M = {
  // Reminders (built at send time from the reminder's details).
  return_title: { en: 'Your return window ends {when}', fr: 'Votre délai de retour se termine {when}', de: 'Ihre Rückgabefrist endet {when}' },
  return_body: { en: 'Return {item} by {date}.', fr: 'Retournez {item} avant le {date}.', de: 'Geben Sie {item} bis zum {date} zurück.' },
  warranty_title: { en: 'Coverage ends {when}', fr: 'La garantie se termine {when}', de: 'Die Garantie endet {when}' },
  warranty_body: {
    en: 'The coverage recorded for your {item} ends {date}.',
    fr: 'La garantie enregistrée pour votre {item} se termine le {date}.',
    de: 'Die für Ihr {item} erfasste Garantie endet am {date}.',
  },
  registration_title: { en: 'Register your {item} {when}', fr: 'Enregistrez votre {item} {when}', de: 'Registrieren Sie Ihr {item} {when}' },
  registration_body: { en: 'Registration deadline: {date}.', fr: "Date limite d'enregistrement : {date}.", de: 'Registrierungsfrist: {date}.' },
  claim_title: { en: 'Time to follow up on your claim', fr: 'Pensez à relancer votre réclamation', de: 'Zeit, bei Ihrer Reklamation nachzufassen' },
  claim_body: { en: 'Check the status of your claim for {item}.', fr: 'Vérifiez où en est votre réclamation pour {item}.', de: 'Prüfen Sie den Stand Ihrer Reklamation für {item}.' },
  maintenance_title: { en: '{item} is due {when}', fr: '{item} : entretien prévu {when}', de: '{item}: Wartung fällig {when}' },
  maintenance_body: { en: 'Scheduled for {date}.', fr: 'Prévu le {date}.', de: 'Geplant für den {date}.' },
  estimate_note: { en: ' (Estimated date — confirm your terms.)', fr: ' (Date estimée — vérifiez vos conditions.)', de: ' (Geschätztes Datum – prüfen Sie Ihre Bedingungen.)' },
  today: { en: 'today', fr: "aujourd'hui", de: 'heute' },
  tomorrow: { en: 'tomorrow', fr: 'demain', de: 'morgen' },
  in_days: { en: 'in {n} days', fr: 'dans {n} jours', de: 'in {n} Tagen' },
  your_item: { en: 'your item', fr: 'votre article', de: 'Ihr Artikel' },

  // Monthly digest.
  digest_title: { en: 'Your monthly Warrantra summary', fr: 'Votre résumé mensuel Warrantra', de: 'Ihre monatliche Warrantra-Übersicht' },
  digest_deadlines_one: { en: '1 upcoming deadline this month', fr: '1 échéance à venir ce mois-ci', de: '1 anstehende Frist in diesem Monat' },
  digest_deadlines: { en: '{n} upcoming deadlines this month', fr: '{n} échéances à venir ce mois-ci', de: '{n} anstehende Fristen in diesem Monat' },
  digest_missing_one: { en: '1 coverage needs details', fr: '1 garantie à compléter', de: '1 Garantie braucht noch Angaben' },
  digest_missing: { en: '{n} coverages need details', fr: '{n} garanties à compléter', de: '{n} Garantien brauchen noch Angaben' },

  // Forwarded receipts.
  forward_ok_title: { en: 'Receipt received', fr: 'Reçu bien arrivé', de: 'Beleg erhalten' },
  forward_ok_one: { en: 'Your forwarded receipt is in Drafts, ready to check.', fr: 'Votre reçu transféré est dans Brouillons, prêt à vérifier.', de: 'Ihr weitergeleiteter Beleg liegt in den Entwürfen und kann geprüft werden.' },
  forward_ok_many: {
    en: '{n} files from your forwarded email are in Drafts, ready to check.',
    fr: '{n} fichiers de votre e-mail transféré sont dans Brouillons, prêts à vérifier.',
    de: '{n} Dateien aus Ihrer weitergeleiteten E-Mail liegen in den Entwürfen und können geprüft werden.',
  },
  forward_fail_title: { en: 'Forwarded email not saved', fr: 'E-mail transféré non enregistré', de: 'Weitergeleitete E-Mail nicht gespeichert' },
  forward_too_large: { en: 'The attachment is over 10 MB.', fr: 'La pièce jointe dépasse 10 Mo.', de: 'Der Anhang ist größer als 10 MB.' },
  forward_storage_full: {
    en: 'Your storage is full. Free some space in the Vault or upgrade.',
    fr: 'Votre stockage est plein. Libérez de la place dans le Coffre ou passez à Pro.',
    de: 'Ihr Speicher ist voll. Schaffen Sie Platz im Tresor oder wechseln Sie zu Pro.',
  },
  forward_daily_limit: {
    en: 'You reached today’s limit of 30 forwarded emails.',
    fr: 'Vous avez atteint la limite de 30 e-mails transférés pour aujourd’hui.',
    de: 'Sie haben das heutige Limit von 30 weitergeleiteten E-Mails erreicht.',
  },
  forward_plan: { en: 'Email forwarding is part of Pro.', fr: 'Le transfert d’e-mails fait partie de Pro.', de: 'E-Mail-Weiterleitung ist Teil von Pro.' },
  forward_sender: {
    en: 'The sender couldn’t be verified, so it was ignored.',
    fr: 'L’expéditeur n’a pas pu être vérifié, l’e-mail a donc été ignoré.',
    de: 'Der Absender konnte nicht bestätigt werden, daher wurde die E-Mail ignoriert.',
  },
  forward_no_files: { en: 'It had no PDF or photo attached.', fr: 'Aucun PDF ni photo n’était joint.', de: 'Es war kein PDF und kein Foto angehängt.' },
  forward_rejected: { en: 'Its attachment couldn’t be used.', fr: 'Sa pièce jointe n’a pas pu être utilisée.', de: 'Der Anhang konnte nicht verwendet werden.' },

  // Household alerts.
  hh_default_name: { en: 'Your household', fr: 'Votre foyer', de: 'Ihr Haushalt' },
  hh_item_updated: { en: '{actor} updated {item}.', fr: '{actor} a modifié {item}.', de: '{actor} hat {item} aktualisiert.' },
  hh_coverage_updated: { en: '{actor} updated the coverage for {item}.', fr: '{actor} a modifié la garantie de {item}.', de: '{actor} hat die Garantie für {item} aktualisiert.' },
  hh_joined: { en: '{actor} joined {household}.', fr: '{actor} a rejoint {household}.', de: '{actor} ist {household} beigetreten.' },
  hh_left: { en: '{actor} left {household}.', fr: '{actor} a quitté {household}.', de: '{actor} hat {household} verlassen.' },
  hh_removed_you: { en: '{actor} removed you from {household}.', fr: '{actor} vous a retiré de {household}.', de: '{actor} hat Sie aus {household} entfernt.' },
  hh_removed_other: { en: '{actor} removed {subject} from {household}.', fr: '{actor} a retiré {subject} de {household}.', de: '{actor} hat {subject} aus {household} entfernt.' },
  hh_role_changed: { en: '{actor} changed what you can do in {household}.', fr: '{actor} a modifié vos droits dans {household}.', de: '{actor} hat Ihre Rechte in {household} geändert.' },
  hh_shared: { en: '{actor} shared {item} with {household}.', fr: '{actor} a partagé {item} avec {household}.', de: '{actor} hat {item} mit {household} geteilt.' },
  hh_unshared: { en: '{actor} stopped sharing {item} with {household}.', fr: '{actor} ne partage plus {item} avec {household}.', de: '{actor} teilt {item} nicht mehr mit {household}.' },
  hh_someone: { en: 'Someone', fr: 'Quelqu’un', de: 'Jemand' },

  // Emails.
  invite_subject: { en: 'You\'re invited to "{household}" on Warrantra', fr: 'Vous êtes invité à rejoindre « {household} » sur Warrantra', de: 'Einladung zu „{household}“ auf Warrantra' },
  invite_text: {
    en: 'You\'ve been invited to join "{household}" on Warrantra.\n\nTo accept:\n1. Open the Warrantra app and sign in with this email address.\n2. Go to Settings → Household → Join with code.\n3. Paste this code:\n\n{code}\n\nThe invitation expires in 7 days. If you weren\'t expecting it, you can ignore this email.',
    fr: 'Vous êtes invité à rejoindre « {household} » sur Warrantra.\n\nPour accepter :\n1. Ouvrez l’app Warrantra et connectez-vous avec cette adresse e-mail.\n2. Allez dans Réglages → Foyer → Rejoindre avec un code.\n3. Collez ce code :\n\n{code}\n\nL’invitation expire dans 7 jours. Si vous ne l’attendiez pas, ignorez cet e-mail.',
    de: 'Sie wurden eingeladen, „{household}“ auf Warrantra beizutreten.\n\nSo nehmen Sie an:\n1. Öffnen Sie die Warrantra-App und melden Sie sich mit dieser E-Mail-Adresse an.\n2. Gehen Sie zu Einstellungen → Haushalt → Mit Code beitreten.\n3. Fügen Sie diesen Code ein:\n\n{code}\n\nDie Einladung läuft in 7 Tagen ab. Wenn Sie sie nicht erwartet haben, ignorieren Sie diese E-Mail.',
  },
  deletion_subject: {
    en: 'Confirm your Warrantra account deletion request',
    fr: 'Confirmez la suppression de votre compte Warrantra',
    de: 'Bestätigen Sie die Löschung Ihres Warrantra-Kontos',
  },
  deletion_text: {
    en: 'We received a request to delete the Warrantra account for this email.\n\nTo continue, open this link within 24 hours:\n{link}\n\n{notice}\n\nIf you did not request this, ignore this email.',
    fr: 'Nous avons reçu une demande de suppression du compte Warrantra associé à cet e-mail.\n\nPour continuer, ouvrez ce lien dans les 24 heures :\n{link}\n\n{notice}\n\nSi vous n’êtes pas à l’origine de cette demande, ignorez cet e-mail.',
    de: 'Wir haben eine Anfrage erhalten, das Warrantra-Konto zu dieser E-Mail-Adresse zu löschen.\n\nÖffnen Sie zum Fortfahren innerhalb von 24 Stunden diesen Link:\n{link}\n\n{notice}\n\nWenn Sie das nicht angefordert haben, ignorieren Sie diese E-Mail.',
  },
  store_notice: {
    en: 'Deleting your account does not cancel an App Store or Google Play subscription. Cancel it in your store account settings to stop renewal.',
    fr: 'Supprimer votre compte n’annule pas un abonnement App Store ou Google Play. Résiliez-le dans les réglages de votre compte store pour arrêter le renouvellement.',
    de: 'Das Löschen Ihres Kontos kündigt kein App-Store- oder Google-Play-Abo. Kündigen Sie es in den Einstellungen Ihres Store-Kontos, um die Verlängerung zu beenden.',
  },
  // Pieces of the HTML emails (the plain-text versions above stay as the text part).
  deletion_heading: { en: 'Confirm account deletion', fr: 'Confirmez la suppression du compte', de: 'Kontolöschung bestätigen' },
  deletion_intro: {
    en: 'We received a request to delete the Warrantra account for this email.',
    fr: 'Nous avons reçu une demande de suppression du compte Warrantra associé à cet e-mail.',
    de: 'Wir haben eine Anfrage erhalten, das Warrantra-Konto zu dieser E-Mail-Adresse zu löschen.',
  },
  deletion_button: { en: 'Continue to delete', fr: 'Continuer vers la suppression', de: 'Weiter zum Löschen' },
  deletion_foot: {
    en: 'The link works for 24 hours. If you did not request this, ignore this email; nothing is deleted.',
    fr: 'Le lien fonctionne pendant 24 heures. Si vous n’êtes pas à l’origine de cette demande, ignorez cet e-mail : rien n’est supprimé.',
    de: 'Der Link gilt 24 Stunden. Wenn Sie das nicht angefordert haben, ignorieren Sie diese E-Mail; es wird nichts gelöscht.',
  },
  invite_heading: { en: 'You\'re invited to "{household}"', fr: 'Invitation à rejoindre « {household} »', de: 'Einladung zu „{household}“' },
  invite_intro: {
    en: 'You\'ve been invited to share a household on Warrantra, so you can see each other\'s receipts and warranties.',
    fr: 'Vous êtes invité à partager un foyer sur Warrantra, pour voir mutuellement vos reçus et garanties.',
    de: 'Sie wurden eingeladen, einen Haushalt auf Warrantra zu teilen, damit Sie gegenseitig Belege und Garantien sehen.',
  },
  invite_steps: {
    en: '1. Open the Warrantra app and sign in with this email address.\n2. Go to Settings → Household → Join with code.\n3. Paste this code:',
    fr: '1. Ouvrez l’app Warrantra et connectez-vous avec cette adresse e-mail.\n2. Allez dans Réglages → Foyer → Rejoindre avec un code.\n3. Collez ce code :',
    de: '1. Öffnen Sie die Warrantra-App und melden Sie sich mit dieser E-Mail-Adresse an.\n2. Gehen Sie zu Einstellungen → Haushalt → Mit Code beitreten.\n3. Fügen Sie diesen Code ein:',
  },
  invite_foot: {
    en: 'The invitation expires in 7 days. If you weren\'t expecting it, you can ignore this email.',
    fr: 'L’invitation expire dans 7 jours. Si vous ne l’attendiez pas, ignorez cet e-mail.',
    de: 'Die Einladung läuft in 7 Tagen ab. Wenn Sie sie nicht erwartet haben, ignorieren Sie diese E-Mail.',
  },
  support_heading: { en: 'We received your request', fr: 'Nous avons bien reçu votre demande', de: 'Wir haben Ihre Anfrage erhalten' },
  support_intro: {
    en: 'Thanks for contacting Warrantra support. We\'ll reply to this address.',
    fr: 'Merci d’avoir contacté le support Warrantra. Nous vous répondrons à cette adresse.',
    de: 'Danke, dass Sie den Warrantra-Support kontaktiert haben. Wir antworten an diese Adresse.',
  },
  support_ref: { en: 'Reference: {ref} · {subject}', fr: 'Référence : {ref} · {subject}', de: 'Referenz: {ref} · {subject}' },
  support_subject: { en: 'We received your request: {subject}', fr: 'Nous avons bien reçu votre demande : {subject}', de: 'Wir haben Ihre Anfrage erhalten: {subject}' },
  support_text: {
    en: 'Thanks for contacting Warrantra support. Reference: {ref}.\nWe\'ll reply to this address.\n\n{email}',
    fr: 'Merci d’avoir contacté le support Warrantra. Référence : {ref}.\nNous vous répondrons à cette adresse.\n\n{email}',
    de: 'Danke, dass Sie den Warrantra-Support kontaktiert haben. Referenz: {ref}.\nWir antworten an diese Adresse.\n\n{email}',
  },
  // Two-factor authentication (security notices).
  mfa_on_subject: { en: 'Two-factor authentication is on', fr: 'La validation en deux étapes est activée', de: 'Die Zwei-Faktor-Authentifizierung ist aktiv' },
  mfa_on_body: {
    en: 'From now on, signing in to Warrantra needs a code from your authenticator app as well as your password or Google account. Keep your backup codes somewhere safe: each one works once if you lose your phone.',
    fr: 'Désormais, la connexion à Warrantra demande un code de votre application d’authentification en plus de votre mot de passe ou de votre compte Google. Gardez vos codes de secours en lieu sûr : chacun fonctionne une fois si vous perdez votre téléphone.',
    de: 'Ab jetzt braucht die Anmeldung bei Warrantra zusätzlich zu Ihrem Passwort oder Google-Konto einen Code aus Ihrer Authenticator-App. Bewahren Sie Ihre Backup-Codes sicher auf: Jeder funktioniert einmal, falls Sie Ihr Telefon verlieren.',
  },
  mfa_off_subject: { en: 'Two-factor authentication is off', fr: 'La validation en deux étapes est désactivée', de: 'Die Zwei-Faktor-Authentifizierung ist aus' },
  mfa_off_body: {
    en: 'Two-factor authentication was turned off for your Warrantra account. Signing in now needs only your password or Google account. You can turn it on again in Settings → Two-factor authentication.',
    fr: 'La validation en deux étapes a été désactivée pour votre compte Warrantra. La connexion ne demande plus que votre mot de passe ou votre compte Google. Vous pouvez la réactiver dans Réglages → Validation en deux étapes.',
    de: 'Die Zwei-Faktor-Authentifizierung wurde für Ihr Warrantra-Konto ausgeschaltet. Für die Anmeldung reicht jetzt Ihr Passwort oder Google-Konto. Sie können sie unter Einstellungen → Zwei-Faktor-Authentifizierung wieder einschalten.',
  },
  mfa_backup_used_subject: { en: 'A backup code was used to sign in', fr: 'Un code de secours a servi à vous connecter', de: 'Ein Backup-Code wurde zur Anmeldung verwendet' },
  mfa_backup_used_body: {
    en: 'Someone signed in to your Warrantra account with a backup code. Two-factor authentication is now off and your other backup codes no longer work. Set it up again on your new phone in Settings → Two-factor authentication.',
    fr: 'Quelqu’un s’est connecté à votre compte Warrantra avec un code de secours. La validation en deux étapes est désormais désactivée et vos autres codes de secours ne fonctionnent plus. Réactivez-la sur votre nouveau téléphone dans Réglages → Validation en deux étapes.',
    de: 'Jemand hat sich mit einem Backup-Code bei Ihrem Warrantra-Konto angemeldet. Die Zwei-Faktor-Authentifizierung ist jetzt aus und Ihre anderen Backup-Codes gelten nicht mehr. Richten Sie sie auf Ihrem neuen Telefon unter Einstellungen → Zwei-Faktor-Authentifizierung neu ein.',
  },
  mfa_codes_new_subject: { en: 'New backup codes created', fr: 'Nouveaux codes de secours créés', de: 'Neue Backup-Codes erstellt' },
  mfa_codes_new_body: {
    en: 'New backup codes were created for your Warrantra account. Your old backup codes no longer work.',
    fr: 'De nouveaux codes de secours ont été créés pour votre compte Warrantra. Les anciens ne fonctionnent plus.',
    de: 'Für Ihr Warrantra-Konto wurden neue Backup-Codes erstellt. Ihre alten Backup-Codes gelten nicht mehr.',
  },
  mfa_foot: {
    en: 'If this wasn’t you, reset your password now and contact {support}.',
    fr: 'Si ce n’était pas vous, réinitialisez votre mot de passe maintenant et contactez {support}.',
    de: 'Wenn Sie das nicht waren, setzen Sie jetzt Ihr Passwort zurück und kontaktieren Sie {support}.',
  },
  test_push_title: {
    en: 'Reminders are working',
    fr: 'Les rappels fonctionnent',
    de: 'Erinnerungen funktionieren',
  },
  test_push_body: {
    en: 'This is how Warrantra will nudge you before a return window or warranty ends.',
    fr: 'C’est ainsi que Warrantra vous préviendra avant la fin d’un délai de retour ou d’une garantie.',
    de: 'So erinnert Warrantra Sie, bevor eine Rückgabefrist oder Garantie endet.',
  },
  recall_push_title: {
    en: 'Safety recall: {item}',
    fr: 'Rappel de sécurité : {item}',
    de: 'Sicherheitsrückruf: {item}',
  },
  recall_push_body_us: {
    en: 'A US safety recall matches this item’s model. Check whether yours is affected.',
    fr: 'Un rappel de sécurité aux États-Unis correspond au modèle de cet article. Vérifiez si le vôtre est concerné.',
    de: 'Ein Sicherheitsrückruf in den USA passt zum Modell dieses Artikels. Prüfen Sie, ob Ihrer betroffen ist.',
  },
  recall_push_body_eu: {
    en: 'An EU safety alert matches this item’s model. Check whether yours is affected.',
    fr: 'Une alerte de sécurité de l’UE correspond au modèle de cet article. Vérifiez si le vôtre est concerné.',
    de: 'Eine EU-Sicherheitswarnung passt zum Modell dieses Artikels. Prüfen Sie, ob Ihrer betroffen ist.',
  },
} satisfies Record<string, Entry>;

export type MsgKey = keyof typeof M;

/** One message in [lang], with {placeholders} filled in. */
export function t(lang: Lang, key: MsgKey, vars: Record<string, string | number> = {}): string {
  const tpl = (M[key] as Entry)[lang] ?? (M[key] as Entry).en;
  return tpl.replace(/\{(\w+)\}/g, (_, k: string) => (k in vars ? String(vars[k]) : `{${k}}`));
}

/** "today", "tomorrow", "in 5 days" */
export function when(lang: Lang, days: number): string {
  if (days <= 0) return t(lang, 'today');
  if (days === 1) return t(lang, 'tomorrow');
  return t(lang, 'in_days', { n: days });
}

/** "December 12" / "12 décembre" / "12. Dezember" for a YYYY-MM-DD date. */
export function dayLabel(lang: Lang, isoDate: string): string {
  const d = new Date(`${isoDate}T12:00:00Z`);
  if (Number.isNaN(d.getTime())) return isoDate;
  const tag = lang === 'fr' ? 'fr-FR' : lang === 'de' ? 'de-DE' : 'en-US';
  return new Intl.DateTimeFormat(tag, { day: 'numeric', month: 'long', timeZone: 'UTC' }).format(d);
}

/** Title and body for a reminder push in [lang]. English keeps the stored text. */
export function reminderText(
  lang: Lang,
  r: { type: string; item: string | null; target: string; daysLeft: number; estimate: boolean; title: string; body: string },
): { title: string; body: string } {
  if (lang === 'en') return { title: r.title, body: r.body };
  const item = r.item ?? t(lang, 'your_item');
  const vars = { item, when: when(lang, r.daysLeft), date: dayLabel(lang, r.target) };
  const pair: Partial<Record<string, [MsgKey, MsgKey]>> = {
    return_deadline: ['return_title', 'return_body'],
    warranty_expiry: ['warranty_title', 'warranty_body'],
    registration_deadline: ['registration_title', 'registration_body'],
    claim_follow_up: ['claim_title', 'claim_body'],
    maintenance_due: ['maintenance_title', 'maintenance_body'],
  };
  const keys = pair[r.type];
  if (!keys) return { title: r.title, body: r.body }; // custom reminders are the person's own words
  let body = t(lang, keys[1], vars);
  if (r.estimate) body += t(lang, 'estimate_note');
  return { title: t(lang, keys[0], vars), body };
}
