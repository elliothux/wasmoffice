import type { PresentationInkLabels } from "./presentation-show-ink.js";
import type { PresentationMediaLabels } from "./presentation-show-media.js";

export interface PresentationShowLabels
  extends PresentationInkLabels, PresentationMediaLabels {
  title: string;
  current: string;
  next: string;
  previous: string;
  first: string;
  last: string;
  end: string;
  saveInk: string;
  fullscreen: string;
  exitFullscreen?: string;
  fullscreenUnavailable?: string;
  animationsSkipped?: string;
  presenter: string;
  presenterVisibility?: string;
  projection?: string;
  more?: string;
  inkOptions?: string;
  links?: string;
  endShort?: string;
  jumpHint?: string;
  notes: string;
  noNotes?: string;
  noNext?: string;
  elapsed: string;
  jump: string;
  pause: string;
  resume: string;
}
export const english: PresentationShowLabels = {
  title: "Slideshow",
  current: "Current slide",
  next: "Next slide",
  previous: "Previous slide",
  first: "First slide",
  last: "Last slide",
  end: "End slideshow",
  saveInk: "Save ink and end",
  fullscreen: "Fullscreen",
  presenter: "Presenter view",
  notes: "Speaker notes",
  elapsed: "Elapsed time",
  jump: "Go to slide",
  pause: "Pause",
  resume: "Resume",
  pen: "Pen",
  penColor: "Pen color",
  clearInk: "Clear slide ink",
  mediaTitle: "Media",
  mediaPlay: "Play media",
  mediaPause: "Pause media",
  mediaStop: "Stop media",
};
