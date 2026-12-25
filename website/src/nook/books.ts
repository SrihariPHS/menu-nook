/** Six on the shelf, as Nook keeps. Public-domain classics, so the shelf needs no one's permission. */
export const books = [
  { id: "jane-eyre", title: "Jane Eyre", author: "Charlotte Brontë", pages: 532, color: "#2f3e52", textColor: "#e9dfc8" },
  { id: "secret-garden", title: "The Secret Garden", author: "Frances Hodgson Burnett", pages: 298, color: "#4d6b4a", textColor: "#f1ead2" },
  { id: "frankenstein", title: "Frankenstein", author: "Mary Shelley", pages: 280, color: "#1f2124", textColor: "#d8d2c4" },
  { id: "pride-prejudice", title: "Pride and Prejudice", author: "Jane Austen", pages: 432, color: "#b1665a", textColor: "#fbefe5" },
  { id: "little-women", title: "Little Women", author: "Louisa May Alcott", pages: 449, color: "#d9c39a", textColor: "#3a2f22" },
  { id: "moby-dick", title: "Moby-Dick", author: "Herman Melville", pages: 625, color: "#26496b", textColor: "#e6edf2" },
] as const

/** Nook says how long is left from how you read; here, a steady two minutes a page. */
export const timeLeft = (pagesLeft: number) => {
  const m = pagesLeft * 2
  const h = Math.floor(m / 60)
  return h ? `About ${h} h ${m % 60} min left` : `About ${m} min left`
}

/** Recordings that are free to share: see the credits at the foot of the page. */
export const tracks = [
  { title: "Clair de lune", artist: "Claude Debussy", length: 276, file: "debussy.m4a", art: ["#3d4f7a", "#c6b4d8"] },
  { title: "Gymnopédie No. 1", artist: "Erik Satie", length: 205, file: "satie.m4a", art: ["#d9a679", "#6e4b6b"] },
  { title: "Spring, first movement", artist: "Antonio Vivaldi", length: 215, file: "vivaldi.m4a", art: ["#7fb38a", "#f2e7b5"] },
] as const
