---
name: carousel-design
description: Compose ordered, editable stills, Stories and documents for private review.
---

1. Use `ca_visuals` only on a request to make or edit artwork. Send action render with the active item, channel, kind (still, feed, story, carousel or document), copy in text and ordered pages. Give every page a stable id, title, altText and family. Use a distinct channel label for each format, such as Instagram · Feed.
2. Match the idea to a family. Use type with body, number with number, quote with attribution in body, comparison with two items, steps with two to five items, chart with labels and values, or split with body. Bleed and annotated need a linked imageId. Annotated also needs a note in body and pointer points. Use cleared images only.
3. For custom layouts use layers in drawing order. On a 1000 by 1000 relative grid, give rect, ellipse, text, number, chart, icon or image a box [left,top,width,height]. Use points for path or polygon. Use ink, accent, onAccent and background for colors. Include the title as a text layer. Check phone size, contrast and every page in order.
4. Revise using action revise with postId, channel, revision and a complete replacement page with its original id. Export only the creator-reviewed revision with action export. Open with itemId and packagePath. Report missing permissions or artwork directly.
