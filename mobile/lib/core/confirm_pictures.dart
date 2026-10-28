/// The 64 pictures for "Confirm it's really …" on a call (ADR-007 Part 4).
///
/// Each phone turns both account keys into 4 of these
/// ([CryptoService.confirmPictureIndexes]); the two people read them aloud.
/// The order of this list is part of the check — never reorder or replace
/// entries, only translate. Hindi and Marathi words to be checked by a
/// native speaker.
class ConfirmPicture {
  const ConfirmPicture(this.emoji, this.english, this.hindi, this.marathi);

  final String emoji;
  final String english;
  final String hindi;
  final String marathi;

  /// [language] is 'en', 'hi' or 'mr'.
  String word(String language) => switch (language) {
        'hi' => hindi,
        'mr' => marathi,
        _ => english,
      };
}

const confirmPictures = <ConfirmPicture>[
  ConfirmPicture('🐘', 'elephant', 'हाथी', 'हत्ती'),
  ConfirmPicture('🌻', 'sunflower', 'सूरजमुखी', 'सूर्यफूल'),
  ConfirmPicture('🚲', 'bicycle', 'साइकिल', 'सायकल'),
  ConfirmPicture('🍋', 'lemon', 'नींबू', 'लिंबू'),
  ConfirmPicture('🐟', 'fish', 'मछली', 'मासा'),
  ConfirmPicture('🌳', 'tree', 'पेड़', 'झाड'),
  ConfirmPicture('🏠', 'house', 'घर', 'घर'),
  ConfirmPicture('⭐', 'star', 'तारा', 'तारा'),
  ConfirmPicture('🌙', 'moon', 'चाँद', 'चंद्र'),
  ConfirmPicture('☀️', 'sun', 'सूरज', 'सूर्य'),
  ConfirmPicture('🍎', 'apple', 'सेब', 'सफरचंद'),
  ConfirmPicture('🍌', 'banana', 'केला', 'केळे'),
  ConfirmPicture('🥭', 'mango', 'आम', 'आंबा'),
  ConfirmPicture('🐄', 'cow', 'गाय', 'गाय'),
  ConfirmPicture('🐒', 'monkey', 'बंदर', 'माकड'),
  ConfirmPicture('🦁', 'lion', 'शेर', 'सिंह'),
  ConfirmPicture('🐯', 'tiger', 'बाघ', 'वाघ'),
  ConfirmPicture('🐍', 'snake', 'साँप', 'साप'),
  ConfirmPicture('🦚', 'peacock', 'मोर', 'मोर'),
  ConfirmPicture('🐦', 'bird', 'चिड़िया', 'पक्षी'),
  ConfirmPicture('🐱', 'cat', 'बिल्ली', 'मांजर'),
  ConfirmPicture('🐶', 'dog', 'कुत्ता', 'कुत्रा'),
  ConfirmPicture('🐴', 'horse', 'घोड़ा', 'घोडा'),
  ConfirmPicture('🐫', 'camel', 'ऊँट', 'उंट'),
  ConfirmPicture('🐢', 'tortoise', 'कछुआ', 'कासव'),
  ConfirmPicture('🦋', 'butterfly', 'तितली', 'फुलपाखरू'),
  ConfirmPicture('🌸', 'flower', 'फूल', 'फूल'),
  ConfirmPicture('🌹', 'rose', 'गुलाब', 'गुलाब'),
  ConfirmPicture('🍅', 'tomato', 'टमाटर', 'टोमॅटो'),
  ConfirmPicture('🥕', 'carrot', 'गाजर', 'गाजर'),
  ConfirmPicture('🌽', 'corn', 'मक्का', 'मका'),
  ConfirmPicture('🥥', 'coconut', 'नारियल', 'नारळ'),
  ConfirmPicture('🍇', 'grapes', 'अंगूर', 'द्राक्षे'),
  ConfirmPicture('🍉', 'watermelon', 'तरबूज', 'कलिंगड'),
  ConfirmPicture('🍍', 'pineapple', 'अनानास', 'अननस'),
  ConfirmPicture('🥛', 'milk', 'दूध', 'दूध'),
  ConfirmPicture('☕', 'tea', 'चाय', 'चहा'),
  ConfirmPicture('🍚', 'rice', 'चावल', 'भात'),
  ConfirmPicture('🚗', 'car', 'गाड़ी', 'गाडी'),
  ConfirmPicture('🚌', 'bus', 'बस', 'बस'),
  ConfirmPicture('🚂', 'train', 'रेलगाड़ी', 'रेल्वे'),
  ConfirmPicture('✈️', 'aeroplane', 'हवाई जहाज़', 'विमान'),
  ConfirmPicture('🚢', 'ship', 'जहाज़', 'जहाज'),
  ConfirmPicture('⛵', 'boat', 'नाव', 'होडी'),
  ConfirmPicture('🏏', 'cricket', 'क्रिकेट', 'क्रिकेट'),
  ConfirmPicture('⚽', 'football', 'फ़ुटबॉल', 'फुटबॉल'),
  ConfirmPicture('🪁', 'kite', 'पतंग', 'पतंग'),
  ConfirmPicture('🥁', 'drum', 'ढोल', 'ढोल'),
  ConfirmPicture('🔔', 'bell', 'घंटी', 'घंटा'),
  ConfirmPicture('🪔', 'lamp', 'दीया', 'पणती'),
  ConfirmPicture('☂️', 'umbrella', 'छाता', 'छत्री'),
  ConfirmPicture('👓', 'glasses', 'चश्मा', 'चष्मा'),
  ConfirmPicture('⌚', 'watch', 'घड़ी', 'घड्याळ'),
  ConfirmPicture('📚', 'books', 'किताबें', 'पुस्तके'),
  ConfirmPicture('✏️', 'pencil', 'पेंसिल', 'पेन्सिल'),
  ConfirmPicture('🎈', 'balloon', 'गुब्बारा', 'फुगा'),
  ConfirmPicture('🌈', 'rainbow', 'इंद्रधनुष', 'इंद्रधनुष्य'),
  ConfirmPicture('☁️', 'cloud', 'बादल', 'ढग'),
  ConfirmPicture('⛰️', 'mountain', 'पहाड़', 'डोंगर'),
  ConfirmPicture('🌊', 'wave', 'लहर', 'लाट'),
  ConfirmPicture('🔥', 'fire', 'आग', 'आग'),
  ConfirmPicture('🌧️', 'rain', 'बारिश', 'पाऊस'),
  ConfirmPicture('🍦', 'ice cream', 'आइसक्रीम', 'आईस्क्रीम'),
  ConfirmPicture('🎁', 'gift', 'तोहफ़ा', 'भेट'),
];
