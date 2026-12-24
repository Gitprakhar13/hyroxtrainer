/// What the person agrees to before their training answers go to Google's
/// AI. Bump `version` whenever the text changes: the app then asks again.
/// Keep the list of what is sent in step with the engine (ai_planner.py
/// athlete_brief and context.py).
public enum AITerms {
    public static let scope = "ai_processing"
    public static let version = "ai-2026-12-24"

    public static let summary: [String] = [
        "Google Gemini, an AI service, writes your plan and reviews it every week.",
        "It gets your goal, schedule, age, height, weight, sex, race and running times, any injuries or limits, and your recent workouts with effort and pain.",
        "If you share Apple Health data with your coach, it also gets averages of your sleep, resting heart rate, heart rate variability, fitness level and active energy.",
        "It never gets your name, email, photo or friends. Google doesn't use what we send to train its AI.",
        "Say no and you still get a full plan, built by our own training rules. You can change this any time in Profile.",
    ]

    public static let full = """
    AI Terms (version \(version))

    1. What it does. If you agree, HyroxTrainer uses Google Gemini, an AI service run by Google Cloud, to write your training plan, to review it once a week and to rebuild it when you accept a bigger change. Our own training rules check everything it writes, and you accept every change yourself.

    2. What is sent. Your race goal and date, race format, training days and session length; your experience, age, height, weight and sex, if you gave them; your running, station and past race times; sore areas and effort limits you told us about; the plan you have now; and your workouts from the last four weeks, with type, length, effort and whether something hurt. If you also turned on Coach data sharing, averages of your sleep time, resting heart rate, heart rate variability, VO2 max and active energy, and the recovery and training load worked out from them.

    3. What is not sent. Your name, email, username, photo, friends, location or any account or device number.

    4. What Google does with it. Google handles it for us to produce the answer. Google says it doesn't use this data to train its AI models without permission, and we haven't given it. Google may keep a copy for up to 24 hours to answer faster, and may log requests to check for abuse of its service.

    5. Your choice. The app works without AI: our own training rules build and adjust your plan. You can turn AI off at any time in Profile > AI coach. Nothing is sent after that, and the plan you have stays.

    6. Changes. If these terms change, the app asks you again, and nothing is sent until you agree.
    """
}
