class ApiException implements Exception {
  const ApiException({
    required this.statusCode,
    required this.message,
    this.errorCode,
    this.body,
  });

  final int statusCode;
  final String message;
  final String? errorCode;
  final String? body;

  @override
  String toString() =>
      'ApiException($statusCode${errorCode != null ? ', $errorCode' : ''}): $message';
}

class UnauthorizedException extends ApiException {
  const UnauthorizedException({
    super.message = 'Session expired. Please sign in again.',
    super.errorCode,
    super.body,
  }) : super(statusCode: 401);
}

class ForbiddenException extends ApiException {
  const ForbiddenException({
    super.message = 'Access forbidden.',
    super.errorCode,
    super.body,
  }) : super(statusCode: 403);
}

class NotFoundException extends ApiException {
  const NotFoundException({
    super.message = 'Resource not found.',
    super.errorCode,
    super.body,
  }) : super(statusCode: 404);
}

class ConflictException extends ApiException {
  const ConflictException({
    super.message = 'Resource conflict.',
    super.errorCode,
    super.body,
  }) : super(statusCode: 409);
}

class PayloadTooLargeException extends ApiException {
  const PayloadTooLargeException({
    super.message = 'Payload too large.',
    super.errorCode,
    super.body,
  }) : super(statusCode: 413);
}

class UnsupportedServerException implements Exception {
  const UnsupportedServerException(this.message);

  final String message;

  @override
  String toString() => 'UnsupportedServerException: $message';
}

class AuthFlowException implements Exception {
  const AuthFlowException(this.message, {this.errorCode});

  final String message;
  final String? errorCode;

  bool get isAccessDenied => errorCode == 'access_denied';

  @override
  String toString() =>
      'AuthFlowException(${errorCode ?? 'error'}): $message';
}
