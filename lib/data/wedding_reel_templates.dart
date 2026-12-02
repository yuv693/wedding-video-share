class WeddingReelTemplate {
  const WeddingReelTemplate({required this.id, required this.category, required this.name, required this.title, required this.caption, required this.warmFilter});
  final String id;
  final String category;
  final String name;
  final String title;
  final String caption;
  final bool warmFilter;
}

const Map<String, List<String>> _weddingReelTemplateNames = {
  'Bride Entry': ['Royal Bridal Walk', 'Phoolon Ki Chadar', 'Palace Entry', 'Soft Slow Motion', 'Red Carpet Bride', 'Cinematic Doorway', 'Flower Shower', 'Family Welcome', 'Golden Hour Entry', 'Classic Bridal Reveal'],
  'Groom Entry': ['Royal Groom Arrival', 'Horse Baraat', 'Vintage Car Entry', 'Sherwani Reveal', 'Dhol Welcome', 'Friends Dance Entry', 'Palace Corridor', 'Smoke and Lights', 'Family استقبال', 'Grand Groom Walk'],
  'Couple Romance': ['Forever Begins', 'Together Always', 'Golden Hour Couple', 'Dreamy Embrace', 'Royal Portraits', 'Garden Romance', 'Sunset Promise', 'Classic Love Story', 'Soft Focus Romance', 'Our New Chapter'],
  'Haldi': ['Yellow Glow', 'Haldi Ceremony', 'Marigold Moments', 'Turmeric Splash', 'Family Haldi Fun', 'Haldi Couple Portrait', 'Sunshine Celebration', 'Traditional Haldi', 'Flower and Turmeric', 'Haldi Highlights'],
  'Mehndi': ['Mehndi Magic', 'Henna Details', 'Bridal Mehndi Reveal', 'Green Garden Mehndi', 'Mehndi Night', 'Hands of Love', 'Traditional Mehndi', 'Mehndi Celebration', 'Close-up Henna', 'Mehndi Memories'],
  'Sangeet': ['Sangeet Night', 'Dance Floor Lights', 'Family Performance', 'Couple Dance', 'Bollywood Night', 'Stage Spotlight', 'Dhol Beats', 'Friends Celebration', 'Grand Sangeet', 'Dance Memories'],
  'Baraat': ['Baraat Beats', 'Dhol Tasha', 'Family Baraat', 'Horse Procession', 'Street Celebration', 'Groom Squad', 'Baraat Dance', 'Royal Procession', 'Wedding Band', 'Baraat Highlights'],
  'Varmala': ['Varmala Moment', 'Flower Shower Varmala', 'First Garland', 'Stage Celebration', 'Couple Exchange', 'Family Blessings', 'Royal Mandap', 'Petal Rain', 'Sacred Moment', 'Varmala Highlights'],
  'Wedding Ceremony': ['Sacred Pheras', 'Mandap Moments', 'Seven Vows', 'Agni Ceremony', 'Traditional Wedding', 'Blessings Together', 'Wedding Rituals', 'Sacred Knot', 'Cinematic Pheras', 'Ceremony Highlights'],
  'Muslim Wedding': ['Nikah Moments', 'Qubool Hai', 'Dua and Blessings', 'Elegant Nikah', 'Bride Reveal', 'Groom Arrival', 'Walima Celebration', 'Family Dua', 'Nikah Highlights', 'Traditional Muslim Wedding'],
  'Gujarati Wedding': ['Gujarati Garba Night', 'Jaan Welcome', 'Mameru Moments', 'Pithi Ceremony', 'Hasta Melap', 'Mandap Muhurat', 'Gujarati Couple Entry', 'Garba Celebration', 'Traditional Gujarati Wedding', 'Gujarati Highlights'],
  'Family & Highlights': ['Family Blessings', 'Parents Emotion', 'Friends Forever', 'Wedding Best Moments', 'Candid Smiles', 'Generations Together', 'Wedding Teaser', 'One Beautiful Day', 'Memory Lane', 'Grand Finale'],
};

const Map<String, String> _weddingReelTemplateCaptions = {
  'Bride Entry': 'A beautiful beginning, surrounded by love.',
  'Groom Entry': 'The celebration begins with a grand arrival.',
  'Couple Romance': 'Two hearts, one beautiful journey.',
  'Haldi': 'Sunshine, smiles and haldi memories.',
  'Mehndi': 'Tradition painted with happiness.',
  'Sangeet': 'Music, dance and unforgettable memories.',
  'Baraat': 'A celebration full of beats and blessings.',
  'Varmala': 'A moment to remember forever.',
  'Wedding Ceremony': 'A promise made for a lifetime.',
  'Muslim Wedding': 'A blessed beginning, together in love.',
  'Gujarati Wedding': 'A beautiful celebration of Gujarati traditions.',
  'Family & Highlights': 'The people and moments that make a wedding special.'
};

final List<WeddingReelTemplate> weddingReelTemplates = [
  for (final category in _weddingReelTemplateNames.entries)
    for (var index = 0; index < category.value.length; index++)
      WeddingReelTemplate(
        id: '${category.key.toLowerCase().replaceAll(' ', '_')}_${index + 1}',
        category: category.key,
        name: category.value[index],
        title: category.value[index],
        caption: _weddingReelTemplateCaptions[category.key]!,
        warmFilter: index.isEven,
      ),
];
