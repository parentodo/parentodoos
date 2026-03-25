import SwiftUI
import UIKit
import AuthenticationServices

struct LoginView: View {
    @Bindable var viewModel: LoginViewModel
    let authRepository: AuthRepository
    @Environment(AppState.self) private var appState

    private var rootViewController: UIViewController? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.windows.first?.rootViewController
    }

    @State private var emailText = ""
    @State private var passwordText = ""
    @State private var isNewAccount = false

    var body: some View {
        VStack(spacing: 24) {
            Spacer()

            Image("start_hero")
                .resizable()
                .scaledToFit()
                .frame(height: 120)

            Text("Parentodo")
                .font(.zenMaru(32))
                .foregroundStyle(Color.parentodoPink)

            Text("ログインしてください")
                .font(.zenMaruMedium(16))
                .foregroundStyle(Color.parentodoText)

            VStack(spacing: 16) {
                // Google Sign-In (custom, matching Apple button style)
                Button {
                    if let vc = rootViewController {
                        Task { await viewModel.signInWithGoogle(presenting: vc) }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image("google_logo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 18, height: 18)
                        Text("Sign in with Google")
                            .font(.system(size: 18, weight: .medium))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(.white)
                    .foregroundStyle(.black.opacity(0.85))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.black.opacity(0.2), lineWidth: 1)
                    )
                }
                .disabled(viewModel.isLoading)

                // Apple Sign-In
                SignInWithAppleButton(.signIn) { request in
                    let hashedNonce = authRepository.generateNonce()
                    request.requestedScopes = [.fullName, .email]
                    request.nonce = hashedNonce
                } onCompletion: { result in
                    Task {
                        if case .success(let auth) = result,
                           let credential = auth.credential as? ASAuthorizationAppleIDCredential,
                           let tokenData = credential.identityToken,
                           let nonce = authRepository.currentRawNonce() {
                            await viewModel.signInWithApple(idToken: tokenData, nonce: nonce)
                        }
                    }
                }
                .signInWithAppleButtonStyle(.black)
                .frame(height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .disabled(viewModel.isLoading)

                // Divider
                HStack {
                    Rectangle().frame(height: 1).foregroundStyle(Color.parentodoLighterGrey)
                    Text("または")
                        .font(.zenMaruRegular(13))
                        .foregroundStyle(Color.parentodoTextSecondary)
                    Rectangle().frame(height: 1).foregroundStyle(Color.parentodoLighterGrey)
                }

                // Email/Password
                VStack(spacing: 12) {
                    TextField("メールアドレス", text: $emailText)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .autocapitalization(.none)
                        .padding()
                        .background(Color.parentodoLighterGrey.opacity(0.5))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    SecureField("パスワード", text: $passwordText)
                        .textContentType(isNewAccount ? .newPassword : .password)
                        .padding()
                        .background(Color.parentodoLighterGrey.opacity(0.5))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    Button {
                        Task {
                            await viewModel.signInWithEmail(
                                email: emailText,
                                password: passwordText,
                                isNewAccount: isNewAccount
                            )
                        }
                    } label: {
                        Text(isNewAccount ? "アカウント作成" : "メールでログイン")
                            .font(.zenMaruMedium(16))
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(Color.parentodoPink)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .disabled(viewModel.isLoading || emailText.isEmpty || passwordText.isEmpty)

                    Button {
                        isNewAccount.toggle()
                    } label: {
                        Text(isNewAccount ? "すでにアカウントをお持ちの方" : "新規アカウント作成")
                            .font(.zenMaruRegular(14))
                            .foregroundStyle(Color.parentodoPink)
                    }
                }
            }

            if let error = viewModel.errorMessage {
                Text(error)
                    .font(.zenMaruRegular(13))
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }

            if viewModel.isLoading {
                ProgressView()
            }

            Spacer()
        }
        .padding(.horizontal, 32)
        .onChange(of: viewModel.isAuthenticated) { _, isAuth in
            if isAuth {
                appState.currentUserUID = viewModel.authResult?.uid
                appState.currentFlow = .onboarding
            }
        }
    }
}
