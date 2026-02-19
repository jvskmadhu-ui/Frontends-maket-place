import Stripe "stripe/stripe";
import AccessControl "authorization/access-control";
import MixinAuthorization "authorization/MixinAuthorization";
import OutCall "http-outcalls/outcall";
import Map "mo:core/Map";
import Text "mo:core/Text";
import Array "mo:core/Array";
import Principal "mo:core/Principal";
import List "mo:core/List";
import Order "mo:core/Order";
import Nat "mo:core/Nat";
import Time "mo:core/Time";
import Int "mo:core/Int";
import Runtime "mo:core/Runtime";

actor {
  let accessControlState = AccessControl.initState();
  include MixinAuthorization(accessControlState);

  // Type Definitions
  public type Profile = {
    id : Text;
    name : Text;
    title : ?Text;
    bio : ?Text;
    avatar : ?Text;
    role : Role;
    rating : Float;
  };

  public type Role = {
    #client;
    #freelancer;
    #admin;
  };

  module OrderStatus {
    public type Status = {
      #placed;
      #inProgress;
      #delivered;
      #completed;
    };
  };

  public type Review = {
    id : Text;
    reviewer : Principal;
    rating : Nat;
    comment : ?Text;
    timestamp : Int;
  };

  public type Service = {
    id : Text;
    name : Text;
    category : Text;
    description : Text;
    price : Nat;
    duration : ?Text;
    status : Text;
    freelancer : Principal;
    averageRating : Float;
    reviews : [Review];
    createdAt : Int;
  };

  public type Message = {
    id : Text;
    content : Text;
    sender : Principal;
    receiver : Principal;
    timestamp : Int;
    unread : Bool;
  };

  public type Project = {
    id : Text;
    title : Text;
    description : Text;
    deadline : ?Text;
    status : Text;
    client : Principal;
    freelancer : Principal;
    paymentStatus : Text;
    orderStatus : OrderStatus.Status;
    messages : [Message];
  };

  public type Dashboard = {
    services : [Service];
    projects : [Project];
  };

  // Persistent State
  let profiles = Map.empty<Principal, Profile>();
  let services = Map.empty<Text, Service>();
  let projects = Map.empty<Text, Project>();

  var stripeConfig : ?Stripe.StripeConfiguration = null;

  // ID Generator
  var nextId = 0;
  func generateId() : Text {
    let id = nextId.toText();
    nextId += 1;
    id;
  };

  // Persisted Temporary Payments State
  let temporaryPaymentsProfiles = Map.empty<Text, Project>();

  // Profiles
  public query ({ caller }) func getCallerUserProfile() : async ?Profile {
    if (not (AccessControl.hasPermission(accessControlState, caller, #user))) {
      Runtime.trap("Unauthorized: Only users can view profiles");
    };
    profiles.get(caller);
  };

  public query ({ caller }) func getUserProfile(user : Principal) : async ?Profile {
    if (caller != user and not AccessControl.isAdmin(accessControlState, caller)) {
      Runtime.trap("Unauthorized: Can only view your own profile or admin can view any");
    };
    profiles.get(user);
  };

  public shared ({ caller }) func saveCallerUserProfile(profile : Profile) : async () {
    if (not (AccessControl.hasPermission(accessControlState, caller, #user))) {
      Runtime.trap("Unauthorized: Only users can save profiles");
    };
    let userProfile = {
      profile with id = generateId();
    };
    profiles.add(caller, userProfile);
  };

  // Marketplace Stripe Integration
  public query func isStripeConfigured() : async Bool {
    stripeConfig != null;
  };

  public shared ({ caller }) func setStripeConfiguration(config : Stripe.StripeConfiguration) : async () {
    if (not AccessControl.isAdmin(accessControlState, caller)) {
      Runtime.trap("Unauthorized: Only admins can set Stripe configuration");
    };
    stripeConfig := ?config;
  };

  public shared ({ caller }) func getStripeSessionStatus(sessionId : Text) : async Stripe.StripeSessionStatus {
    switch (stripeConfig) {
      case (null) { Runtime.trap("Stripe not configured") };
      case (?config) { await Stripe.getSessionStatus(config, sessionId, transform) };
    };
  };

  public query func transform(input : OutCall.TransformationInput) : async OutCall.TransformationOutput {
    OutCall.transform(input);
  };

  public shared ({ caller }) func createCheckoutSession(items : [Stripe.ShoppingItem], successUrl : Text, cancelUrl : Text) : async Text {
    if (not (AccessControl.hasPermission(accessControlState, caller, #user))) {
      Runtime.trap("Unauthorized: Only verified users can create checkout sessions");
    };

    switch (stripeConfig) {
      case (null) { Runtime.trap("Stripe not configured") };
      case (?config) { await Stripe.createCheckoutSession(config, caller, items, successUrl, cancelUrl, transform) };
    };
  };

  // Services
  public shared ({ caller }) func addService(name : Text, category : Text, description : Text, price : Nat, duration : ?Text) : async Service {
    if (not (AccessControl.hasPermission(accessControlState, caller, #user))) {
      Runtime.trap("Unauthorized: Only verified users can add services");
    };

    let id = generateId();
    let service : Service = {
      id;
      name;
      category;
      description;
      price;
      duration;
      status = "active";
      freelancer = caller;
      averageRating = 0.0;
      reviews = [];
      createdAt = Time.now();
    };
    services.add(id, service);
    service;
  };

  public query ({ caller }) func getServices() : async [Service] {
    services.values().toArray();
  };

  public query ({ caller }) func getService(serviceId : Text) : async ?Service {
    services.get(serviceId);
  };

  public shared ({ caller }) func updateService(serviceId : Text, updated : Service) : async () {
    if (not (AccessControl.hasPermission(accessControlState, caller, #user))) {
      Runtime.trap("Unauthorized: Only verified users can update services");
    };
    switch (services.get(serviceId)) {
      case (?service) {
        if (service.freelancer != caller) {
          Runtime.trap("Unauthorized: Only the service owner can update this service");
        };
      };
      case (null) {
        Runtime.trap("Service not found");
      };
    };
    services.add(serviceId, updated);
  };

  public shared ({ caller }) func deleteService(serviceId : Text) : async () {
    if (not (AccessControl.hasPermission(accessControlState, caller, #user))) {
      Runtime.trap("Unauthorized: Only verified users can delete services");
    };

    switch (services.get(serviceId)) {
      case (?service) {
        if (service.freelancer != caller) {
          Runtime.trap("Unauthorized: Only the service owner can delete this service");
        };
      };
      case (null) {
        Runtime.trap("Service not found");
      };
    };
    services.remove(serviceId);
  };

  public query ({ caller }) func getUserServices(user : Principal) : async [Service] {
    services.values().filter(func(service) { service.freelancer == user }).toArray();
  };

  // Projects & Bookings
  public shared ({ caller }) func startBooking(freelancer : Principal, title : Text, price : Nat, serviceIds : ?[Text]) : async Text {
    if (not (AccessControl.hasPermission(accessControlState, caller, #user))) {
      Runtime.trap("Unauthorized: Only verified users can book projects");
    };

    let id = generateId();
    let project : Project = {
      id;
      title;
      description = "Project for " # title;
      deadline = null;
      client = caller;
      freelancer;
      paymentStatus = "pending";
      orderStatus = #placed;
      status = "active";
      messages = [];
    };

    temporaryPaymentsProfiles.add(id, project);
    id;
  };

  public shared ({ caller }) func completePaymentAndInitiateProject(checkoutSessionId : Text) : async () {
    switch (stripeConfig) {
      case (null) { Runtime.trap("Stripe not configured") };
      case (?config) {
        switch (await Stripe.getSessionStatus(config, checkoutSessionId, transform)) {
          case (#failed _) { Runtime.trap("Payment not successful in Stripe") };
          case (#completed complete) {
            switch (complete.userPrincipal) {
              case (null) { Runtime.trap("Unexpected error, no user principal in Stripe reply") };
              case (?user) {
                switch (temporaryPaymentsProfiles.get(checkoutSessionId)) {
                  case (null) { Runtime.trap("Could not find temporary project associated with Stripe ID") };
                  case (?proj) {
                    let newProject = {
                      proj with id = checkoutSessionId;
                      paymentStatus = "completed";
                    };
                    projects.add(checkoutSessionId, newProject);
                  };
                };
              };
            };
          };
        };
      };
    };
  };

  public query ({ caller }) func getProject(projectId : Text) : async ?Project {
    projects.get(projectId);
  };

  public shared ({ caller }) func updateProject(projectId : Text, updated : Project) : async () {
    if (not (AccessControl.hasPermission(accessControlState, caller, #user))) {
      Runtime.trap("Unauthorized: Only verified users can update projects");
    };
    switch (projects.get(projectId)) {
      case (?project) {
        if (project.client != caller) {
          Runtime.trap("Unauthorized: Only the project owner can update this project");
        };
      };
      case (null) {
        Runtime.trap("Project not found");
      };
    };
    projects.add(projectId, updated);
  };

  public shared ({ caller }) func addMessage(projectId : Text, content : Text) : async Message {
    if (not (AccessControl.hasPermission(accessControlState, caller, #user))) {
      Runtime.trap("Unauthorized: Only verified users can add messages");
    };

    switch (projects.get(projectId)) {
      case (?project) {
        let id = generateId();
        let message : Message = {
          id;
          content;
          sender = caller;
          receiver = project.freelancer;
          timestamp = Time.now();
          unread = true;
        };
        let newMessages = project.messages.concat([message]);
        let newProject = {
          id = project.id;
          title = project.title;
          description = project.description;
          deadline = project.deadline;
          status = project.status;
          client = project.client;
          freelancer = project.freelancer;
          paymentStatus = project.paymentStatus;
          orderStatus = project.orderStatus;
          messages = newMessages;
        };
        projects.add(projectId, newProject);
        message;
      };
      case (null) { Runtime.trap("Project not found") };
    };
  };

  public query ({ caller }) func getProjectFeed(user : Principal) : async [Project] {
    projects.values().filter(func(project) { project.client == user }).toArray();
  };

  public query ({ caller }) func getProjectMessages(projectId : Text) : async [Message] {
    switch (projects.get(projectId)) {
      case (?project) { project.messages };
      case (null) { [] };
    };
  };

  public shared ({ caller }) func markMessagesAsRead(projectId : Text) : async () {
    if (not (AccessControl.hasPermission(accessControlState, caller, #user))) {
      Runtime.trap("Unauthorized: Only verified users can mark messages as read");
    };

    switch (projects.get(projectId)) {
      case (?project) {
        let updatedMessages = project.messages.map(
          func(msg) {
            { msg with unread = false };
          }
        );
        let updatedProject = {
          id = project.id;
          title = project.title;
          description = project.description;
          deadline = project.deadline;
          status = project.status;
          client = project.client;
          freelancer = project.freelancer;
          paymentStatus = project.paymentStatus;
          orderStatus = project.orderStatus;
          messages = updatedMessages;
        };
        projects.add(projectId, updatedProject);
      };
      case (null) { Runtime.trap("Project not found") };
    };
  };

  // Reviews
  public shared ({ caller }) func addReview(serviceId : Text, rating : Nat, comment : ?Text) : async Review {
    if (not (AccessControl.hasPermission(accessControlState, caller, #user))) {
      Runtime.trap("Unauthorized: Only verified users can add reviews");
    };

    if (rating < 1 or rating > 5) {
      Runtime.trap("Rating must be between 1 and 5");
    };

    switch (services.get(serviceId)) {
      case (?service) {
        let id = generateId();
        let review : Review = {
          id;
          reviewer = caller;
          rating;
          comment;
          timestamp = Time.now();
        };

        let updatedReviews = service.reviews.concat([review]);
        let reviewCount = updatedReviews.size();
        let totalRating = updatedReviews.foldLeft(0, func(sum, review) { sum + review.rating });
        let averageRating = if (reviewCount > 0) {
          totalRating.toFloat() / reviewCount.toFloat();
        } else { 0.0 };

        let updatedService = {
          id = service.id;
          name = service.name;
          description = service.description;
          category = service.category;
          price = service.price;
          duration = service.duration;
          status = service.status;
          freelancer = service.freelancer;
          averageRating;
          reviews = updatedReviews;
          createdAt = service.createdAt;
        };
        services.add(serviceId, updatedService);
        review;
      };
      case (null) { Runtime.trap("Service not found") };
    };
  };

  public query ({ caller }) func getServiceReviews(serviceId : Text) : async [Review] {
    switch (services.get(serviceId)) {
      case (?service) { service.reviews };
      case (null) { [] };
    };
  };

  public query ({ caller }) func getReviews() : async [Review] {
    let allReviews = List.empty<Review>();

    let servicesValues = services.values();
    servicesValues.forEach(func(service) {
      let serviceReviews = service.reviews;
      allReviews.addAll(serviceReviews.values());
    });

    allReviews.toArray();
  };

  // Service Search and Filtering
  public query ({ caller }) func searchServices(category : ?Text, minRating : ?Nat, priceRange : ?(Nat, Nat), order : ?Order.Order) : async [Service] {
    var filteredIter = services.values().filter(
      func(service) {
        switch (category) {
          case (?cat) { service.category == cat };
          case (null) { true };
        };
      }
    ).filter(
      func(service) {
        switch (minRating) {
          case (?rating) { service.averageRating >= rating.toFloat() };
          case (null) { true };
        };
      }
    ).filter(
      func(service) {
        switch (priceRange) {
          case (?(min, max)) { service.price >= min and service.price <= max };
          case (null) { true };
        };
      }
    );

    let filtered = filteredIter.toArray();
    let sorted = filtered.sort(
      func(a, b) {
        if (a.price < b.price) { #less } else if (a.price == b.price) { #equal } else { #greater };
      }
    );

    sorted;
  };

  // Fallback (Soft) Payments Support INTERNAL (Eventually Replaced by Stripe)
  public shared ({ caller }) func createOrderWithInternalPayments(freelancer : Principal, title : Text, price : Nat, serviceIds : ?[Text]) : async Project {
    if (not (AccessControl.hasPermission(accessControlState, caller, #user))) {
      Runtime.trap("Unauthorized: Only verified users can book projects");
    };

    let project : Project = {
      id = generateId();
      title;
      description = "Project for " # title;
      deadline = null;
      client = caller;
      freelancer;
      paymentStatus = "completed";
      orderStatus = #placed;
      status = "active";
      messages = [];
    };
    projects.add(project.id, project);
    project;
  };
};
