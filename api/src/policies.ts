import { Hono } from "hono";

/**
 * The privacy policy and the separate consumer health data policy
 * (Washington's My Health My Data Act asks for its own page and link).
 * Public pages: the app and the App Store listing link to them.
 *
 * Keep them true: when the app stores, sends or shares something new,
 * change the text and UPDATED here, the AI Terms (AITerms.swift), the
 * Health Data Terms (Coach.swift) and PrivacyInfo.xcprivacy with it.
 */
const UPDATED = "December 24, 2026";

type Section = [title: string, ...paragraphs: (string | string[])[]];

function contactLine(email?: string) {
  return email
    ? `Write to <a href="mailto:${escape(email)}">${escape(email)}</a>.`
    : "Use the support contact on HyroxTrainer's App Store page.";
}

const privacy = (contact: string): Section[] => [
  ["The short version",
    "HyroxTrainer uses your data to build your training plan, coach you and show you your progress. We don't sell it, we don't use it for ads and we don't track you in other apps or on websites. You can download it or delete it in the app at any time."],
  ["What we store",
    [
      "<b>Your account:</b> your name and email from Apple or Google if you sign up, your username, and a photo if you add one. As a guest, only a random account number.",
      "<b>Your training:</b> your race goal, answers about training and past races, plans, workouts, effort, heart rate, distance, notes and whether something hurt.",
      "<b>Health answers and Apple Health data:</b> see the <a href=\"/health-privacy\">Consumer Health Data Privacy Policy</a>.",
      "<b>Friends:</b> who you follow, your followers, reactions, invites, and people you mute, block or report.",
      "<b>Your phone:</b> a notification address and your time zone, if you allow notifications.",
    ],
    "Like any online service, our hosting providers' systems log technical details of requests, such as the network address and time, to run and protect the service."],
  ["What other people see",
    "Everyone signed in can find you by name or username and see your photo. Your followers see your race goal, how many sessions you did this week and your finished workouts with type, time and distance. A profile is public unless you make it private; then you approve each follower. Profiles of people who tell us they are under 18 start private. Workouts imported from Apple Health aren't shown unless you turn that on. You can change all of this in Profile > Privacy, and hide or delete single workouts in Progress.",
    "Heart rate, effort, pain, notes and health data are never shown to other people."],
  ["Who works for us",
    "These companies handle data for us so the app can run:",
    [
      "<b>Supabase:</b> database and sign-in, in the United States.",
      "<b>Google Cloud:</b> our servers, in the United States, and, only if you agree to the AI Terms in the app, Google Gemini, which writes and reviews your plan. It doesn't get your name, email or account number.",
      "<b>Apple:</b> delivers notifications. <b>Apple and Google</b> confirm who you are when you sign in with them.",
    ],
    "We may also share data when the law requires it."],
  ["How long we keep it",
    "Your data stays until you delete it. Delete Account in Profile removes your account, plans, workouts, health answers, photo and follows from our database right away. A guest's data is deleted 30 days after the phone switches to another account. Copies in backups go when those backups expire. A record that an account was deleted, with its random number and no name, stays."],
  ["Your choices",
    [
      "<b>See and take your data:</b> Profile > Download My Data.",
      "<b>Correct it:</b> edit your profile in the app, or write to us.",
      "<b>Delete it:</b> one workout in Progress, a plan in Plan, or everything with Delete Account.",
      "<b>Say no:</b> turn off the AI coach, Coach data sharing or notifications at any time. The app keeps working.",
    ]],
  ["Security",
    "Data travels encrypted and is stored encrypted by our hosting providers. Injuries, limits, age, height, weight and sex from your plan answers are also encrypted by our own servers before they are stored. No system is perfectly safe; if something happens to your data, we tell you as the law requires."],
  ["Children", "HyroxTrainer is not for children under 13, and we don't knowingly collect their data. If you think a child has an account, tell us and we delete it."],
  ["Changes and contact", `If this policy changes, the new version and its date appear here. If the change matters to you, the app tells you first. Questions or requests: ${contact}`],
];

const health = (contact: string): Section[] => [
  ["About this policy",
    "This policy covers consumer health data, as Washington's My Health My Data Act and similar laws call it. It adds to our <a href=\"/privacy\">Privacy Policy</a>."],
  ["What we collect, and why",
    [
      "<b>Answers when you build a plan,</b> if you give them: sore areas and injuries, effort limits, age, height, weight and sex. They keep the plan safe and at the right level for you.",
      "<b>Your workouts:</b> type, time, distance, effort, average heart rate, notes and whether something hurt. They show your progress and adjust your plan.",
      "<b>A daily summary from Apple Health,</b> only if you turn on Coach data sharing: resting heart rate, heart rate variability, sleep time, VO2 max and active energy.",
      "<b>What we work out from these:</b> training load and how recovered you are, to suggest plan changes that you accept or decline.",
    ],
    "We use this data only to coach you and to show it to you. Never for ads, and never to decide anything outside your training."],
  ["Where it comes from", "From you, and from Apple Health on your iPhone and the watch or apps that write to it, with your permission."],
  ["What we share, and with whom",
    "We don't sell consumer health data. The companies that run the service for us handle it only on our instructions:",
    [
      "<b>Hosting and database companies</b> (Supabase and Google Cloud, in the United States) store and process all of the data above.",
      "<b>An AI service</b> (Google Gemini on Google Cloud), only if you agree to the AI Terms: your plan answers, your recent workouts, and averages of the Apple Health summary if you share it. Never your name, email or account number.",
    ],
    "Your followers see finished workouts with type, time and distance, as you set in Profile > Privacy. We have no affiliates that receive this data."],
  ["Your rights",
    "You can ask whether we have your health data, get a copy, withdraw your consent and have it deleted. In the app:",
    [
      "<b>Get a copy:</b> Profile > Download My Data.",
      "<b>Withdraw consent:</b> turn off Coach data sharing (this also deletes the daily summaries) or the AI coach in Profile.",
      "<b>Delete:</b> Delete Account in Profile, or Delete My Data if you're a guest. Single workouts can be deleted in Progress.",
    ],
    `For anything else, including a list of the companies that received your data: ${contact} We answer within 45 days. If we say no, you can appeal by replying to our answer. If the appeal is refused, you can complain to the Washington State Attorney General at <a href="https://www.atg.wa.gov/file-complaint">atg.wa.gov/file-complaint</a>, or to your own state's attorney general.`],
  ["Changes", "We won't collect, use or share other kinds of health data, or use it for other reasons, without telling you here and asking for your consent first."],
];

const escape = (s: string) => s.replace(/[&<>"']/g, (ch) => `&#${ch.charCodeAt(0)};`);

function page(title: string, sections: Section[]) {
  const body = sections.map(([heading, ...parts]) =>
    `<h2>${heading}</h2>\n${parts.map((p) => typeof p === "string" ? `<p>${p}</p>` : `<ul>${p.map((i) => `<li>${i}</li>`).join("\n")}</ul>`).join("\n")}`);
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light dark">
<title>${title} | HyroxTrainer</title>
<style>
body { font: 17px/1.55 -apple-system, system-ui, sans-serif; max-width: 42rem; margin: 0 auto; padding: 2rem 1.25rem 4rem; }
h1 { font-size: 1.75rem; line-height: 1.2; margin: 0 0 .25rem; }
h2 { font-size: 1.2rem; margin: 2rem 0 .5rem; }
li { margin: .5rem 0; }
.date { opacity: .7; margin-top: 0; }
</style>
</head>
<body>
<h1>${title}</h1>
<p class="date">HyroxTrainer. Last updated ${UPDATED}</p>
${body.join("\n")}
</body>
</html>
`;
}

export function policyRoutes(contactEmail?: string) {
  const app = new Hono();
  const contact = contactLine(contactEmail?.trim() || undefined);
  app.get("/privacy", (c) => c.html(page("Privacy Policy", privacy(contact))));
  app.get("/health-privacy", (c) => c.html(page("Consumer Health Data Privacy Policy", health(contact))));
  return app;
}
