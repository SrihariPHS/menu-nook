//! Speaking practice: short questions that arrive on a schedule, answered by typing or dictating.

mod prompts;

use crate::{Calendar, Date, Uuid};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Topic {
    Wisdom,
    Interview,
    Senior,
    Rephrase,
    Explain,
    Composure,
    Persuade,
}

impl Topic {
    pub const ALL: [Topic; 7] =
        [Self::Wisdom, Self::Interview, Self::Senior, Self::Rephrase, Self::Explain, Self::Composure, Self::Persuade];
    /// The calm, composed, big-picture ones, on until you choose otherwise.
    pub const USUAL: [Topic; 3] = [Self::Wisdom, Self::Senior, Self::Composure];

    pub fn id(self) -> &'static str {
        self.facts().0
    }
    pub fn label(self) -> &'static str {
        self.facts().1
    }
    pub fn symbol(self) -> &'static str {
        self.facts().2
    }
    fn facts(self) -> (&'static str, &'static str, &'static str) {
        match self {
            Self::Wisdom => ("wisdom", "Big questions", "mountain.2"),
            Self::Interview => ("interview", "Interview", "person.crop.rectangle"),
            Self::Senior => ("senior", "Senior people", "building.columns"),
            Self::Rephrase => ("rephrase", "Rephrase it", "arrow.triangle.2.circlepath"),
            Self::Explain => ("explain", "Explain clearly", "lightbulb"),
            Self::Composure => ("composure", "Stay composed", "leaf"),
            Self::Persuade => ("persuade", "Make a case", "hand.raised"),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Prompt {
    pub id: &'static str,
    pub topic: Topic,
    pub text: &'static str,
    /// Openers and turns of phrase that suit this question.
    pub phrases: [&'static str; 3],
}

pub fn prompts() -> impl Iterator<Item = Prompt> + Clone {
    prompts::PROMPTS.iter().map(|&(id, topic, text, phrases)| Prompt { id, topic, text, phrases })
}
pub fn prompt(id: &str) -> Option<Prompt> {
    prompts().find(|p| p.id == id)
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Phrase {
    pub term: String,
    pub why: String,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Answer {
    pub id: Uuid,
    pub date: Date,
    #[serde(rename = "promptID")]
    pub prompt_id: String,
    pub topic: Topic,
    pub question: String,
    pub answer: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub polished: Option<String>,
    pub phrases: Vec<Phrase>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tip: Option<String>,
}

impl Answer {
    pub fn new(to: Prompt, answer: &str, date: Date) -> Self {
        Self {
            id: Uuid::new(),
            date,
            prompt_id: to.id.into(),
            topic: to.topic,
            question: to.text.into(),
            answer: answer.into(),
            polished: None,
            phrases: vec![],
            tip: None,
        }
    }
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct SpeakState {
    #[serde(default, deserialize_with = "crate::json::or_default")]
    pub history: Vec<Answer>,
    /// When each question was last asked, so they take turns.
    #[serde(default, deserialize_with = "crate::json::or_default")]
    pub asked: BTreeMap<String, Date>,
}

impl SpeakState {
    pub const MOST: usize = 200;
    pub fn record(&mut self, a: Answer) {
        self.history.retain(|h| h.id != a.id);
        self.history.insert(0, a);
        self.history.truncate(Self::MOST);
    }
}

/// The question asked longest ago among the chosen topics (never asked first). `pick` chooses among `n` equals.
pub fn next(topics: &[Topic], asked: &BTreeMap<String, Date>, pick: impl FnOnce(usize) -> usize) -> Option<Prompt> {
    let when = |p: &Prompt| asked.get(p.id).copied().unwrap_or(Date::DISTANT_PAST);
    let chosen: Vec<Prompt> = prompts().filter(|p| topics.contains(&p.topic)).collect();
    let pool = if chosen.is_empty() { prompts().collect() } else { chosen };
    let oldest = pool.iter().map(when).min_by(|a, b| a.0.total_cmp(&b.0))?;
    let ties: Vec<Prompt> = pool.into_iter().filter(|p| when(p) == oldest).collect();
    ties.get(pick(ties.len()).min(ties.len() - 1)).copied()
}

/// Is this inside the daily hours? In minutes after midnight; they may run past it.
pub fn within(date: Date, from: i32, to: i32, cal: &Calendar) -> bool {
    let p = cal.parts(date);
    let m = p.hour * 60 + p.minute;
    if from == to {
        true
    } else if from < to {
        (from..to).contains(&m)
    } else {
        m >= from || m < to
    }
}
