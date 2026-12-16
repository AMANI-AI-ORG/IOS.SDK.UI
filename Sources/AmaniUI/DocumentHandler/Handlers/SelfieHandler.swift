//
//  SelfieRunnable.swift
//  AmaniUIv1
//
//  Created by Deniz Can on 3.11.2022.
//

import AmaniSDK
import UIKit

class SelfieHandler: DocumentHandler {
  weak var topVC: UIViewController?
  var stepViewModel: KYCStepViewModel
  var docID: DocumentID
  var stepView: UIView?
  
  // Might be Selfie, AutoSelfie or PoseEstimation.
  private var selfieModule: Any!

  // Pose V2's preparation screen forces the user to watch the guide animation
  // once (its continue button stays disabled for a delay). On a "Try Again"
  // retry from the confirmation screen, the user has already sat through it,
  // so subsequent visits skip the wait. Scoped to this handler instance, i.e.
  // per selfie document-step - a fresh step gets a fresh handler and starts
  // this back at false.
  private var hasShownPoseV2PreparationScreen = false

  required init(topVC: UIViewController, stepVM: KYCStepViewModel, docID: DocumentID) {
    self.topVC = topVC
    self.stepViewModel = stepVM
    self.docID = docID
  }
  
  func start(
    docStep: AmaniSDK.DocumentStepModel,
    version: AmaniSDK.DocumentVersion,
    workingStepIndex: Int,
    completion: @escaping (Result<KYCStepViewModel, KYCStepError>) -> Void
  ) {
    guard let selfieType = version.selfieType else {
      completion(.failure(.configError))
      return
    }

    if AmaniUI.sharedInstance.uiVersion == .v2 {
      startV2(selfieType: selfieType, docStep: docStep, version: version, completion: completion)
      return
    }

     //Only for posev2 bypassing intro animation
    if selfieType == -2 {
      let containerVC = ContainerViewController()
      containerVC.docID = self.docID
      containerVC.stepConfig = stepViewModel.stepConfig
      containerVC.bypassIntroForPoseV2 = true
      containerVC.setDisappearCallback { [weak self] in
        self?.stepView?.removeFromSuperview()
      }
      
      containerVC.bind(
        animationName: nil,
        docStep: version.steps![steps.front.rawValue],
        step: .front,
        docID: docID
      ) { [weak self, weak containerVC] in
        guard let self = self, let containerVC = containerVC else { return }
        
        guard let stepView = self.runPoseEstimationV2(
          step: docStep,
          version: version,
          onUIStateChanged: { [weak containerVC] state in
            containerVC?.handlePoseEstimationV2UIState(state, selfieType: selfieType)
          },
          completion: completion
        ) else {
          completion(.failure(.moduleError))
          return
        }
        
        self.stepView = stepView
        containerVC.view.addSubview(stepView)
        containerVC.view.bringSubviewToFront(stepView)
      }
      
      self.topVC?.navigationController?.pushViewController(containerVC, animated: true)
      return
    }
    
    let animationVC = ContainerViewController()
    animationVC.docID = self.docID
    animationVC.stepConfig = stepViewModel.stepConfig
    animationVC.setDisappearCallback { [weak self] in
      self?.stepView?.removeFromSuperview()
    }
    
    animationVC.bind(
      animationName: version.type!,
      docStep: version.steps![steps.front.rawValue],
      step: steps.front,
      docID: docID
    ) { [weak self] in
      guard let self = self else { return }
      
      let producedStepView: UIView?
      
      if selfieType == -1 {
        producedStepView = self.runManualSelfie(
          step: docStep,
          version: version,
          completion: completion
        )
      } else if selfieType == 0 {
        producedStepView = self.runAutoSelfie(
          step: docStep,
          version: version,
          completion: completion
        )
      } else if selfieType >= 1 {
        producedStepView = self.runPoseEstimation(
          step: docStep,
          version: version,
          completion: completion
        )
      } else {
        producedStepView = nil
      }
      
      guard let stepView = producedStepView else {
        completion(.failure(.moduleError))
        return
      }
      
      self.stepView = stepView
      animationVC.view.addSubview(stepView)
      animationVC.view.bringSubviewToFront(stepView)
    }
    
    self.topVC?.navigationController?.pushViewController(animationVC, animated: true)
  }

  private func startV2(
    selfieType: Int,
    docStep: AmaniSDK.DocumentStepModel,
    version: AmaniSDK.DocumentVersion,
    completion: @escaping (Result<KYCStepViewModel, KYCStepError>) -> Void
  ) {
    //Only for posev2 bypassing intro animation
    if selfieType == -2 {
      let containerVC = ContainerV2ViewController()
      containerVC.setDisappearCallback { [weak self] in
        self?.stepView?.removeFromSuperview()
      }

      containerVC.bind(
        animationName: nil,
        docStep: version.steps![steps.front.rawValue],
        documentVersion: version,
        docID: docID,
        step: .front,
        totalSteps: 1,
        isSelfie: true,
        bypassIntro: true
      ) { [weak self, weak containerVC] in
        guard let self = self, let containerVC = containerVC else { return }

        // "Try Again" pops back to this (bypassed) screen — re-arm its latch so it
        // auto-restarts the capture on reappearance instead of staying permanently spent.
        guard let stepView = self.runPoseEstimationV2(
          step: docStep,
          version: version,
          onUIStateChanged: { [weak containerVC] state in
            containerVC?.handlePoseEstimationV2UIState(state, selfieType: selfieType)
          },
          retake: { [weak containerVC] in
            containerVC?.resetBoundFlow()
          },
          completion: completion
        ) else {
          completion(.failure(.moduleError))
          return
        }

        self.stepView = stepView
        containerVC.view.addSubview(stepView)
        containerVC.view.bringSubviewToFront(stepView)
      }

      self.topVC?.navigationController?.pushViewController(containerVC, animated: true)
      return
    }

    // Pose estimation (selfieType >= 1) gets a two-screen guide (primary then secondary),
    // matching V1's existing 2-step pose-estimation instruction sequence. Manual/auto
    // selfie (selfieType -1 / 0) only ever had one instruction step, so they keep one screen.
    let showsSecondaryGuide = selfieType >= 1
    let totalGuideSteps = showsSecondaryGuide ? 2 : 1

    let primaryVC = ContainerV2ViewController()
    primaryVC.setDisappearCallback { [weak self] in
      self?.stepView?.removeFromSuperview()
    }
    primaryVC.bind(
      animationName: version.type,
      docStep: version.steps![steps.front.rawValue],
      documentVersion: version,
      docID: docID,
      step: .front,
      totalSteps: totalGuideSteps,
      isSelfie: true,
      bypassIntro: false
    ) { [weak self, weak primaryVC] in
      guard let self = self else { return }

      if showsSecondaryGuide {
        self.showSecondarySelfieGuide(
          selfieType: selfieType,
          docStep: docStep,
          version: version,
          completion: completion
        )
      } else if let primaryVC = primaryVC {
        self.startSelfieCapture(
          selfieType: selfieType,
          docStep: docStep,
          version: version,
          hostVC: primaryVC,
          completion: completion
        )
      }
    }

    self.topVC?.navigationController?.pushViewController(primaryVC, animated: true)
  }

  private func showSecondarySelfieGuide(
    selfieType: Int,
    docStep: AmaniSDK.DocumentStepModel,
    version: AmaniSDK.DocumentVersion,
    completion: @escaping (Result<KYCStepViewModel, KYCStepError>) -> Void
  ) {
    let secondaryVC = ContainerV2ViewController()
    secondaryVC.setDisappearCallback { [weak self] in
      self?.stepView?.removeFromSuperview()
    }
    secondaryVC.bind(
      animationName: version.type,
      docStep: version.steps![steps.front.rawValue],
      documentVersion: version,
      docID: docID,
      step: .back,
      totalSteps: 2,
      isSelfie: true,
      bypassIntro: false
    ) { [weak self, weak secondaryVC] in
      guard let self = self, let secondaryVC = secondaryVC else { return }
      self.startSelfieCapture(
        selfieType: selfieType,
        docStep: docStep,
        version: version,
        hostVC: secondaryVC,
        completion: completion
      )
    }
    self.topVC?.navigationController?.pushViewController(secondaryVC, animated: true)
  }

  private func startSelfieCapture(
    selfieType: Int,
    docStep: AmaniSDK.DocumentStepModel,
    version: AmaniSDK.DocumentVersion,
    hostVC: ContainerV2ViewController,
    completion: @escaping (Result<KYCStepViewModel, KYCStepError>) -> Void
  ) {
    // "Try Again" pops back to hostVC — re-arm its latch so tapping Continue/Open Camera
    // again re-invokes the bound capture-start flow instead of being silently ignored.
    let retake: () -> Void = { [weak hostVC] in
      hostVC?.resetBoundFlow()
    }

    let producedStepView: UIView?

    if selfieType == -1 {
      producedStepView = runManualSelfie(step: docStep, version: version, retake: retake, completion: completion)
    } else if selfieType == 0 {
      producedStepView = runAutoSelfie(step: docStep, version: version, retake: retake, completion: completion)
    } else if selfieType >= 1 {
      producedStepView = runPoseEstimation(step: docStep, version: version, retake: retake, completion: completion)
    } else {
      producedStepView = nil
    }

    guard let stepView = producedStepView else {
      completion(.failure(.moduleError))
      return
    }

    self.stepView = stepView
    hostVC.view.addSubview(stepView)
    hostVC.view.bringSubviewToFront(stepView)
  }

  deinit {
    selfieModule = nil
  }

  func upload(completion: @escaping ((Bool?, [String : Any]?) -> Void)) {
    guard let selfieModule = selfieModule else { return }
    
    if (selfieModule is Selfie) {
      (selfieModule as! Selfie).upload( location: AmaniUI.sharedInstance.location) { [weak self] result in
        completion(result,nil)
      }
    } else if (selfieModule is AutoSelfie){
      (selfieModule as! AutoSelfie).upload(location: AmaniUI.sharedInstance.location) { [weak self]  result in
        completion(result,nil)
      }
    } else if (selfieModule is PoseEstimation) {
      (selfieModule as! PoseEstimation).upload(location: AmaniUI.sharedInstance.location){ [weak self] result in
        completion(result,nil)
      }
    }
    
  }
  
  func goNextStep( completion: @escaping (Result<KYCStepViewModel, KYCStepError>) -> Void) {
    DispatchQueue.main.async {
      completion(.success(self.stepViewModel))
      self.topVC?.navigationController?.popToViewController(ofClass: HomeViewController.self)
    }
  }
  
  private func runManualSelfie(step: DocumentStepModel, version: DocumentVersion, retake: (() -> Void)? = nil, completion: @escaping (Result<KYCStepViewModel, KYCStepError>) -> Void) -> UIView?{
    selfieModule = Amani.sharedInstance.selfie()
    guard let currentSelfieModule = selfieModule as? Selfie else {
      print("cant return")
      return nil
    }

    do {

      stepView = try currentSelfieModule.start { [weak self] image in
        self?.stepView?.removeFromSuperview()
        DispatchQueue.main.async {
          self?.startConfirmVC(image: image, docStep: step, docVer: version, retake: retake) { [weak self] () in
            self?.goNextStep(completion: completion)
          }
        }
      }
      return stepView
    } catch let err {
      print(err)
      completion(.failure(.moduleError))
      return nil
    }
  }
  
  
  private func runAutoSelfie(step: DocumentStepModel, version: DocumentVersion, retake: (() -> Void)? = nil, completion: @escaping (Result<KYCStepViewModel, KYCStepError>) -> Void)-> UIView? {
    selfieModule = Amani.sharedInstance.autoSelfie()
    
    guard let currentSelfieModule = selfieModule as? AutoSelfie else {
      print("cant return")
      return nil
    }
    do {
      var infoMessages:[autoSelfieInfoState:String] = [:]
      var screenConfig:[autoSelfieConfigState:String] = [:]
      if let generalConfig =  try Amani.sharedInstance.appConfig().getApplicationConfig().generalconfigs{

        screenConfig[.primaryButtonBackgroundColor] = generalConfig.primaryButtonBackgroundColor
        screenConfig[.appBackgroundColor] = generalConfig.appBackground
        screenConfig[.appFontColor] = generalConfig.appFontColor
      }
      infoMessages[.faceTooSmall] = version.faceIsTooFarText
      infoMessages[.notInArea] = version.faceNotInsideText
      infoMessages[.captureDescription] = step.captureDescription
      infoMessages[.completed] = version.completedText
      infoMessages[.faceIsOk] = version.faceIsOkText

      screenConfig[.ovalBorderColor] = version.ovalViewStartColor
      screenConfig[.ovalBorderSuccessColor] = version.ovalViewSuccessColor

      currentSelfieModule.setScreenConfigs(screenConfig: screenConfig)
      currentSelfieModule.setInfoMessages(infoMessages: infoMessages)
      
      stepView = try currentSelfieModule.start { [weak self]  image in
        self?.stepView?.removeFromSuperview()
        DispatchQueue.main.async {
          self?.startConfirmVC(image: image, docStep: step, docVer: version, retake: retake) { [weak self] () in
            self?.goNextStep(completion: completion)
          }
        }
      }
      return stepView
    } catch let err {
      print(err)
      completion(.failure(.moduleError))
      return nil
    }
  }


  private func runPoseEstimation(
    step: DocumentStepModel,
    version: DocumentVersion,
    retake: (() -> Void)? = nil,
    completion: @escaping (Result<KYCStepViewModel, KYCStepError>) -> Void
  ) -> UIView? {
    let poseCount = version.selfieType ?? 1
    
    do {
      var infoMessages: [poseState: String] = [:]
      var screenConfig: [poseConfigState: String] = [:]
      
      if let generalConfig = try Amani.sharedInstance.appConfig().getApplicationConfig().generalconfigs {
        infoMessages[.next] = generalConfig.continueText
        infoMessages[.confirm] = generalConfig.confirmText
        infoMessages[.tryAgain] = generalConfig.tryAgainText
        screenConfig[.buttonRadius] = String(generalConfig.buttonRadius ?? 10)
        screenConfig[.primaryButtonBackgroundColor] = generalConfig.primaryButtonBackgroundColor
        screenConfig[.primaryButtonTextColor] = generalConfig.primaryButtonTextColor
        screenConfig[.appBackgroundColor] = generalConfig.appBackground
        screenConfig[.appFontColor] = generalConfig.appFontColor
      }
      
      infoMessages[.lookStraight] = version.keepStraightText
      infoMessages[.wrongPose] = version.faceNotStraightText
      infoMessages[.faceTooSmall] = version.faceIsTooFarText
      infoMessages[.turnDown] = version.turnDownText
      infoMessages[.turnUp] = version.turnUpText
      infoMessages[.turnLeft] = version.turnLeftText
      infoMessages[.turnRight] = version.turnRightText
      infoMessages[.notInArea] = version.faceNotInsideText
      infoMessages[.holdPhoneVertically] = version.holdStable
      infoMessages[.informationScreenDesc1] = version.informationScreenDesc1
      infoMessages[.informationScreenDesc2] = version.informationScreenDesc2
      infoMessages[.informationScreenTitle] = version.informationScreenTitle
      infoMessages[.captureDescription] = step.captureDescription
      infoMessages[.descriptionHeader] = step.captureTitle
      infoMessages[.errorTitle] = version.selfieAlertTitle
      infoMessages[.errorMessage] = version.selfieAlertDescription
      infoMessages[.closedEyes] = version.closedEyesText
      infoMessages[.completed] = version.completedText
      infoMessages[.faceIsOk] = version.faceIsOkText

      screenConfig[.ovalBorderColor] = version.ovalViewStartColor
      screenConfig[.ovalBorderSuccessColor] = version.ovalViewSuccessColor
      screenConfig[.poseCount] = String(poseCount)
      screenConfig[.secondaryGuideVisibility] = "\(version.showOnlyArrow ?? true)"
      
      let poseModule = Amani.sharedInstance.poseEstimation()
      self.selfieModule = poseModule
      
      let builder = poseModule.v1
        .setInfoMessages(infoMessages: infoMessages)
        .setScreenConfig(screenConfig: screenConfig)
        .setVideoRecording(enabled: version.recordVideo ?? false)
        .setOnGuidanceChanged { [weak self] guidance in
          self?.playPoseEstimationGuidanceVoice(guidance)
        }

      stepView = try builder.start { [weak self] image in
        self?.stopPoseEstimationGuidanceVoice()
        self?.stepView?.removeFromSuperview()
        DispatchQueue.main.async {
          self?.startConfirmVC(image: image, docStep: step, docVer: version, retake: retake) { [weak self] in
            self?.goNextStep(completion: completion)
          }
        }
      }

      return stepView
    } catch {
      stopPoseEstimationGuidanceVoice()
      print("runPoseEstimation error:", error)
      completion(.failure(.moduleError))
      return nil
    }
  }

  /// Voice key played for each `PoseEstimationGuidance` stage, read from the voices JSON
  /// loaded via the app config's `ttsVoices` field (see `AmaniUI.sharedInstance.voiceAssistant`).
  private func voiceKey(for guidance: PoseEstimationGuidance) -> String {
    switch guidance {
    case .straight: return "VOICE_SE_STRAIGHT"
    case .left: return "VOICE_SE_LEFT"
    case .right: return "VOICE_SE_RIGHT"
    case .up: return "VOICE_SE_UP"
    case .down: return "VOICE_SE_DOWN"
    }
  }

  private func playPoseEstimationGuidanceVoice(_ guidance: PoseEstimationGuidance) {
    Task { @MainActor in
      do {
        try await AmaniUI.sharedInstance.voiceAssistant?.stop()
        try await AmaniUI.sharedInstance.voiceAssistant?.play(key: voiceKey(for: guidance))
      } catch {
        debugPrint("VoiceAssistant play failed for pose guidance \(guidance): \(error)")
      }
    }
  }

  private func stopPoseEstimationGuidanceVoice() {
    Task { @MainActor in
      try? await AmaniUI.sharedInstance.voiceAssistant?.stop()
    }
  }

  private func runPoseEstimationV2(
    step: DocumentStepModel,
    version: DocumentVersion,
    onUIStateChanged: ((PoseEstimationV2UIState) -> Void)? = nil,
    retake: (() -> Void)? = nil,
    completion: @escaping (Result<KYCStepViewModel, KYCStepError>) -> Void
  ) -> UIView? {
    do {
      var infoMessages: [PoseEstimationV2TextKey: String] = [:]
      var screenConfig: [PoseEstimationV2ColorKey: String] = [:]
      
      if let generalConfig = try Amani.sharedInstance.appConfig().getApplicationConfig().generalconfigs {
        screenConfig[.appBackgroundColor] = generalConfig.appBackground
        screenConfig[.appFontColor] = generalConfig.appFontColor
      }
      
      infoMessages[.lookStraight] = version.keepStraightText
      infoMessages[.turnLeft] = version.turnLeftText
      infoMessages[.turnRight] = version.turnRightText
      infoMessages[.notInArea] = version.faceNotInsideText
      infoMessages[.faceTooFar] = version.faceIsTooFarText
      infoMessages[.holdPhoneVertically] = version.holdStable
      infoMessages[.keepRotating] = step.captureDescription
      infoMessages[.completed] = ""
      
      // AmaniSDK's `progressRingColor`/`progressRingTrackColor` internal mapping was
      // corrected to match Android's naming (progressRingColor = the moving arc,
      // progressRingTrackColor = the dim base ring) - these two values are swapped
      // here to match, so the actual rendered colors are unchanged.
      screenConfig[.progressRingColor] = version.ovalViewSuccessColor
      screenConfig[.progressRingTrackColor] = version.ovalViewStartColor
      
      let poseModule = Amani.sharedInstance.poseEstimation()
      self.selfieModule = poseModule
      
      let builder = poseModule.v2
        .setSelfiePreparationVideoURL(AmaniUI.sharedInstance.preparationVideoURL)
        .setInfoMessages(infoMessages: infoMessages)
        .setScreenConfig(screenConfig: screenConfig)
        .setVideoRecording(enabled: version.recordVideo ?? false)
        .setStraightGuideImage(UIImage(named: "v2PoseStraightGuide", in: AmaniUI.sharedInstance.getBundle(), compatibleWith: nil))
        .setPreparationButtonEnableDelay(
          hasShownPoseV2PreparationScreen
            ? 0
            : PoseEstimationV2Builder.defaultPreparationButtonEnableDelay
        )

      // Always observe UI state ourselves (regardless of whether the caller also
      // wants updates) so we catch preparationScreenDidShow and can skip the wait
      // on the next retry; forward to the caller's callback when present.
      builder.setOnUIStateChanged { [weak self] state in
        switch state {
        case .preparationScreenDidShow:
          self?.hasShownPoseV2PreparationScreen = true
        case .preparationStartButtonTapped, .captureFlowDidStart:
          break
        }
        onUIStateChanged?(state)
      }

      stepView = try builder.start { [weak self] image in
        self?.stepView?.removeFromSuperview()

        DispatchQueue.main.async {
          self?.startConfirmVC(image: image, docStep: step, docVer: version, retake: retake) { [weak self] in
            self?.goNextStep(completion: completion)
          }
        }
      }

      return stepView
    } catch {
      print("runPoseEstimationV2 error:", error)
      completion(.failure(.moduleError))
      return nil
    }
  }
  
}

