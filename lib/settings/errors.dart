/// What to tell the user for a core error code.
String errorText(String code) => switch (code) {
  'auth' => 'The server did not accept these details',
  'offline' => 'The server cannot be reached',
  'invalid' => 'Check the address',
  'unsupported' => 'This server does not tell whose drive this is',
  'proxy' => 'A sign-in page is in the way (an authentication proxy)',
  'exists' => 'A server is connected already',
  'not_found' => 'The sign-in expired; start again',
  _ => 'Something went wrong ($code)',
};
